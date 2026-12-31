#!/usr/bin/env python3
"""Ревью и исправление своей ветки перед PR.

Каждый шаг — отдельный запуск агента с пустым контекстом (то же, что /clear).
Память между шагами — журнал journal.json, его ведёт скрипт, а не агент.

  ревью по направлениям -> проверка замечаний -> фиксы по одному -> ревью только фиксов -> ...

Всё происходит в отдельном worktree на ветке pre-pr/<твоя-ветка>:
  <папка проекта>/../.reviews/<проект>/pre-pr__<ветка>         код
  <папка проекта>/../.reviews/<проект>/pre-pr__<ветка>.files   отчёт, журнал, логи

Нужен только Python 3.9+ и git. Промпты лежат рядом, в папке prompts/.
"""
import argparse
import concurrent.futures
import fcntl
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
PRIORITIES = ["P0", "P1", "P2", "P3"]
BASES = ["main", "master", "develop", "dev"]
CHECK_SCRIPTS = ["lint", "typecheck", "type-check", "check-types", "tsc", "test"]
TASK_PREFIX = "ai-task/"  # ветки, в которых работает task.py
NOT_IN_DIFF = ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "poetry.lock", "uv.lock"]

# read — ревью и проверка, write — исправление. Промпт всегда идёт в stdin.
# {out} — файл для последнего сообщения агента; если его нет в команде, ответ берётся из stdout.
# Переопределить без правки файла: git config --global prepr.gigacode.read "gigacode --approval-mode plan"
CLAUDE = ["claude", "-p", "--no-session-persistence", "--strict-mcp-config", "--permission-prompts", "none"]
CLAUDE_READ = "Read,Grep,Glob,Bash(git status:*),Bash(git diff:*),Bash(git log:*),Bash(git show:*),Bash(git blame:*),Bash(git grep:*)"
# через zsh: codex в ~/.zshrc — функция с прокси и проверкой VPN
CODEX = ["zsh", "-ic", 'codex "$@"', "codex", "exec", "--ephemeral", "--color", "never", "-o", "{out}"]
AGENTS = {
    "claude": {
        "read": CLAUDE + ["--permission-mode", "dontAsk", "--disallowedTools", "Edit,Write,NotebookEdit",
                          "--allowedTools", CLAUDE_READ],
        "write": CLAUDE + ["--permission-mode", "acceptEdits", "--allowedTools", CLAUDE_READ + ",Edit,Write"],
    },
    "codex": {
        "read": CODEX + ["-s", "read-only", "-"],
        "write": CODEX + ["-s", "workspace-write", "-"],
    },
    "gigacode": {
        "read": ["gigacode", "--approval-mode", "default"],
        "write": ["gigacode", "--approval-mode", "auto-edit"],
    },
}


class Stop(Exception):
    """Понятная пользователю причина остановки."""


def say(text=""):
    print(f"{time.strftime('%H:%M:%S')}  {text}" if text else "", flush=True)


# ── процессы ───────────────────────────────────────────────

running = set()
running_lock = threading.Lock()
stopping = threading.Event()


def kill_group(proc):
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        pass


def kill_all():
    stopping.set()
    with running_lock:
        for proc in list(running):
            kill_group(proc)


def run(cmd, cwd, stdin="", timeout=1800, shell=False, env=None):
    """Запуск в своей сессии: так zsh -i не борется за терминал, а таймаут убивает и потомков."""
    with running_lock:
        if stopping.is_set():
            return 130, "", "остановлено"
        proc = subprocess.Popen(
            cmd, cwd=str(cwd), shell=shell, text=True, errors="replace", start_new_session=True,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            env={**os.environ, **(env or {})})
        running.add(proc)
    try:
        out, err = proc.communicate(stdin, timeout=timeout)
        return proc.returncode, out, err
    except subprocess.TimeoutExpired:
        kill_group(proc)
        out, err = proc.communicate()
        return 124, out, err + f"\nпревышено время: {timeout} с"
    except BaseException:  # Ctrl+C: иначе агент продолжит править файлы без нас
        kill_group(proc)
        raise
    finally:
        with running_lock:
            running.discard(proc)


def git(cwd, *args, check=True):
    r = subprocess.run(["git", *args], cwd=str(cwd), text=True, errors="replace",
                       stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if check and r.returncode != 0:
        raise Stop(f"git {' '.join(args)}\n{r.stderr.strip()}")
    return r.stdout.strip() if r.returncode == 0 else None


def is_ancestor(cwd, old, new):
    return git(cwd, "merge-base", "--is-ancestor", old, new, check=False) is not None


# ── агент ──────────────────────────────────────────────────

def agent_command(name, mode):
    custom = git(Path.cwd(), "config", "--get", f"prepr.{name}.{mode}", check=False)
    return shlex.split(custom) if custom else AGENTS[name][mode]


def extract_json(text, key):
    """Последний JSON-объект с нужным ключом: модели любят писать текст вокруг."""
    decoder, found, i = json.JSONDecoder(strict=False), None, text.find("{")
    while i != -1:
        try:
            value, end = decoder.raw_decode(text, i)
        except ValueError:
            end = i + 1
        else:
            if isinstance(value, dict) and key in value:
                found = value
        i = text.find("{", end)
    return found


class Agent:
    def __init__(self, name, logs, timeout):
        self.name, self.logs, self.timeout = name, logs, timeout
        self.count, self.lock = 0, threading.Lock()

    def ask(self, mode, step, prompt, key, cwd):
        """Новый процесс — новый контекст. Две попытки, потом None."""
        for _ in range(2):
            if stopping.is_set():
                return None
            with self.lock:
                self.count += 1
                base = self.logs / f"{self.count:03d}-{re.sub(r'[^0-9A-Za-zА-Яа-яЁё]+', '-', step).strip('-')}"
            out_file = Path(f"{base}.answer.md")
            template = agent_command(self.name, mode)
            cmd = [part.replace("{out}", str(out_file)) for part in template]
            code, out, err = run(cmd, cwd, prompt, self.timeout)
            answer = out_file.read_text(errors="replace") if out_file.exists() else out
            Path(f"{base}.log").write_text(
                f"$ {shlex.join(cmd)}\nкод выхода: {code}\n\n── промпт ──\n{prompt}\n\n── ответ ──\n{answer}\n\n── stderr ──\n{err}\n")
            data = extract_json(answer, key) if code == 0 else None
            if data is not None:
                return data
            if not stopping.is_set():
                tail = (err.strip() or out.strip() or "пустой ответ").splitlines()[-1][:200]
                say(f"  ! {step}: " + (f"агент завершился с кодом {code}: {tail}" if code else "в ответе нет нужного JSON"))
                say(f"    лог: {base}.log")
        return None


def prompt(name, **values):
    text = (HERE / "prompts" / f"{name}.md").read_text()
    # одним проходом, чтобы {{...}} внутри подставленного текста не раскрывалось
    return re.sub(r"\{\{(\w+)\}\}", lambda m: values.get(m.group(1), ""), text)


def directions():
    text = (HERE / "prompts" / "directions.md").read_text()
    return [(p.split("\n", 1)[0].strip(), p.split("\n", 1)[1].strip())
            for p in re.split(r"^## ", text, flags=re.M)[1:]]


# ── журнал ─────────────────────────────────────────────────
# Статусы: new -> fixed | rejected | duplicate | note (P3) | ask (решает человек) | open (не удалось исправить)

class Journal:
    def __init__(self, files):
        self.path = files / "journal.json"
        self.data = {"next": 1, "base": None, "reviewed": None, "items": []}
        if self.path.exists():
            self.data.update(json.loads(self.path.read_text()))

    def save(self):
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.data, ensure_ascii=False, indent=2))
        tmp.replace(self.path)

    @property
    def items(self):
        return self.data["items"]

    def add(self, raw, source):
        if not isinstance(raw, dict) or not raw.get("title"):
            return None
        item = {k: str(raw.get(k) or "") for k in ("file", "line", "title", "scenario", "impact", "fix")}
        priority = str(raw.get("priority", "")).upper()
        item.update(id=f"F{self.data['next']}", source=source, status="new", reason="",
                    priority=priority if priority in PRIORITIES else "P2")
        self.data["next"] += 1
        self.items.append(item)
        return item

    def by(self, *statuses):
        found = [i for i in self.items if i["status"] in statuses]
        return sorted(found, key=lambda i: PRIORITIES.index(i["priority"]))

    def known(self):
        """Что уже разобрано: чтобы следующий агент не поднимал это снова."""
        lines = []
        for item in self.items:
            place = f"{item['file']}:{item['line']} — {item['title']}"
            if item["status"] == "rejected":
                lines.append(f"- отклонено: {place}. Причина: {item['reason']}")
            elif item["status"] == "fixed":
                decision = f". Решение автора: {item['decision']}" if item.get("decision") else ""
                lines.append(f"- исправлено: {place}{decision}")
            elif item["status"] in ("note", "ask", "open"):
                lines.append(f"- уже в отчёте: {place}")
        if not lines:
            return ""
        return ("Эти замечания уже разобраны, повторно их не поднимай. Исключение — исправление, "
                "которое не работает или само сломало код:\n" + "\n".join(lines))


def parse_fix(texts, journal):
    """«F5 F8, F11» или «F6 возвращать 404»: сначала номера, остальное — решение автора."""
    chosen = []
    for text in texts:
        m = re.match(r"\s*((?:F\d+\b[\s,;:]*)+)(.*)", text, re.S | re.I)
        if not m:
            raise Stop(f"не понял «{text}». Примеры: --fix \"F5 F8\" или --fix \"F6 возвращать 404\"")
        for number in re.findall(r"F\d+", m.group(1).upper()):
            item = next((i for i in journal.items if i["id"] == number), None)
            if not item:
                raise Stop(f"нет замечания {number}")
            if item["status"] == "fixed":
                raise Stop(f"{number} уже исправлено: {item['commit']}")
            if item["status"] == "duplicate":
                raise Stop(f"{number} — дубль: {item['reason']}")
            if m.group(2).strip():
                item["decision"] = m.group(2).strip()
            if item not in chosen:
                chosen.append(item)
    return chosen


def describe(item):
    return (f"### {item['id']} [{item['priority']}] {item['title']}\n"
            f"Место: {item['file']}:{item['line']}\n"
            f"Сценарий: {item['scenario']}\nПоследствия: {item['impact']}\nПредлагаемое решение: {item['fix']}")


# ── worktree ───────────────────────────────────────────────

class Paths:
    def __init__(self, prefix="pre-pr/"):
        top = git(Path.cwd(), "rev-parse", "--show-toplevel", check=False)
        if not top:
            raise Stop("текущая папка не в git-репозитории")
        self.source = Path(top)
        self.branch = git(self.source, "symbolic-ref", "--short", "-q", "HEAD", check=False)
        if not self.branch:
            raise Stop("сейчас не выбрана ветка (detached HEAD)")
        if self.branch.startswith(prefix):
            raise Stop(f"{self.branch} — уже рабочая ветка скрипта, запусти из своей папки проекта")
        main = Path(git(self.source, "worktree", "list", "--porcelain").splitlines()[0][len("worktree "):])
        self.work_branch = prefix + self.branch
        self.tree = main.parent / ".reviews" / main.name / self.work_branch.replace("/", "__")
        if self.branch.startswith(TASK_PREFIX) and Path(f"{self.source}.files", "task.json").exists():
            self.work_branch, self.tree = self.branch, self.source  # worktree от task.py и так отдельный
        self.files = Path(f"{self.tree}.files")
        self.logs = self.files / "logs"
        self.report = self.files / "report.md"


def find_base(p, wanted):
    """Точка, от которой ветка ушла: ближайшая из основных веток."""
    if wanted:
        refs = [wanted]
    else:
        head = git(p.source, "symbolic-ref", "-q", "--short", "refs/remotes/origin/HEAD", check=False)
        refs = ([head] if head else []) + [f"origin/{b}" for b in BASES] + BASES
    best = None
    for ref in refs:
        if ref in (p.branch, f"origin/{p.branch}"):
            continue
        sha = git(p.source, "merge-base", ref, "HEAD", check=False)
        count = int(git(p.source, "rev-list", "--count", f"{sha}..HEAD")) if sha else 0
        if count and (best is None or count < best[2]):
            best = (ref, sha, count)
    if not best:
        raise Stop("не нашёл коммитов, которых нет в основной ветке. Укажи базу: --base origin/main")
    return best


def copy_ignored(p):
    """Только игнорируемые git'ом файлы: иначе .env мог бы попасть в коммит."""
    listing = ["ls-files", "-z", "--others", "--ignored", "--exclude-standard"]
    envs = git(p.source, *listing, "--", ":(glob)**/.env", ":(glob)**/.env.*", ":(exclude,glob)**/node_modules/**")
    for name in filter(None, envs.split("\0")):
        target = p.tree / name
        if not os.path.lexists(target):
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(p.source / name, target)
    for name in filter(None, git(p.source, *listing, "--directory").split("\0")):
        folder = name.rstrip("/")
        target = p.tree / folder
        if Path(folder).name != "node_modules" or os.path.lexists(target) or not target.parent.is_dir():
            continue
        say(f"Копирую {folder}")
        flags = ["-cR"] if sys.platform == "darwin" else ["-R", "--reflink=auto"]
        code, _, err = run(["cp", *flags, str(p.source / folder), str(target)], p.source)
        if code:
            shutil.rmtree(target, ignore_errors=True)
            say(f"  ! не удалось скопировать {folder}: {err.strip()[:200]}")


def open_tree(p):
    """Worktree на рабочей ветке: взять готовый или создать."""
    git(p.source, "worktree", "prune")
    if (p.tree / ".git").exists():
        if git(p.tree, "symbolic-ref", "--short", "-q", "HEAD", check=False) != p.work_branch:
            raise Stop(f"в {p.tree} открыта другая ветка")
    elif git(p.source, "rev-parse", "--verify", "-q", f"refs/heads/{p.work_branch}", check=False):
        git(p.source, "worktree", "add", "--quiet", str(p.tree), p.work_branch)
    else:
        git(p.source, "worktree", "add", "--quiet", "--no-track", "-b", p.work_branch, str(p.tree), p.branch)


def fill_tree(p):
    """То, чего нет в git: служебная папка, .env и node_modules."""
    scratch = p.tree / ".pre-pr"
    scratch.mkdir(exist_ok=True)
    (scratch / ".gitignore").write_text("*\n")  # папка игнорирует сама себя
    copy_ignored(p)


def prepare_tree(p):
    dirty = git(p.source, "status", "--porcelain")
    if dirty:
        raise Stop(f"есть незакоммиченное, в проверку оно не попадёт. Сначала сделай коммит или stash:\n{dirty}")

    exists = git(p.source, "rev-parse", "--verify", "-q", f"refs/heads/{p.work_branch}", check=False)
    if exists and not is_ancestor(p.source, p.work_branch, p.branch):
        # разрешено продолжить, только если пользователь ничего не добавил в свою ветку
        if not is_ancestor(p.source, p.branch, p.work_branch):
            raise Stop(f"{p.work_branch} и {p.branch} разошлись. Забери фиксы: git merge {p.work_branch}\n"
                       f"или выбрось их: git worktree remove --force {shlex.quote(str(p.tree))}; "
                       f"git branch -D {p.work_branch}")
        say(f"Продолжаю с незабранными фиксами из {p.work_branch}")

    open_tree(p)
    dirty = git(p.tree, "status", "--porcelain")
    if dirty:
        raise Stop(f"в {p.tree} есть незакоммиченные правки, разберись с ними:\n{dirty}")
    if is_ancestor(p.tree, "HEAD", p.branch):
        git(p.tree, "merge", "--quiet", "--ff-only", p.branch)
    fill_tree(p)


def discard(p):
    """Откат к последнему коммиту. Только в своём worktree; игнорируемые файлы остаются."""
    git(p.tree, "reset", "--quiet", "--hard", "HEAD")
    git(p.tree, "clean", "-fdq")


def guard_readonly(p):
    """Ревьюер не должен менять код. Если агент всё же изменил, выбрасываем."""
    if git(p.tree, "status", "--porcelain"):
        say("  ! ревьюер изменил файлы, откатываю")
        discard(p)


def write_diff(p, rng):
    exclude = [f":(exclude,glob)**/{name}" for name in NOT_IN_DIFF]
    diff = git(p.tree, "diff", "--no-ext-diff", "--no-color", "--stat", "--patch", rng, "--", ".", *exclude)
    (p.tree / ".pre-pr" / "diff.patch").write_text(diff + "\n")


def task_note(p):
    """Задание от task.py: чтобы ревьюер не принял задуманное за ошибку."""
    path = p.files / "task.json"
    if not path.exists():
        return ""
    return ("Изменения сделаны по заданию ниже. То, что задание прямо требует, — не ошибка. "
            f"Само задание выполнять не нужно.\n\n<task>\n{json.loads(path.read_text())['task']}\n</task>")


# ── проверки проекта ───────────────────────────────────────

def find_checks(p, from_args):
    if from_args:
        return from_args
    saved = git(p.source, "config", "--get-all", "prepr.check", check=False)
    if saved:
        return saved.splitlines()
    try:
        scripts = json.loads((p.tree / "package.json").read_text()).get("scripts", {})
    except (OSError, ValueError):
        return []
    locks = {"pnpm-lock.yaml": "pnpm", "yarn.lock": "yarn", "bun.lock": "bun", "bun.lockb": "bun"}
    manager = next((m for lock, m in locks.items() if (p.tree / lock).exists()), "npm")
    return [f"{manager} run {s}" for s in CHECK_SCRIPTS if s in scripts]


def run_checks(p, checks, timeout):
    """Возвращает {команда: хвост вывода} для упавших."""
    failed = {}
    for cmd in checks:
        code, out, err = run(cmd, p.tree, timeout=timeout, shell=True, env={"CI": "1"})
        if code:
            failed[cmd] = (out + "\n" + err).strip()[-6000:]
    return failed


# ── шаги ───────────────────────────────────────────────────

class Pipeline:
    def __init__(self, p, args, journal):
        self.p, self.args, self.journal = p, args, journal
        self.reviewer = Agent(args.reviewer or args.agent, p.logs, args.timeout)
        self.fixer = Agent(args.fixer or args.agent, p.logs, args.timeout)
        self.fixer.count = 500  # чтобы номера логов не пересекались
        self.incomplete, self.checks, self.broken = [], [], {}

    def read_step(self, step, text, key):
        return self.reviewer.ask("read", step, text, key, self.p.tree)

    def review(self, rng, full):
        write_diff(self.p, rng)
        if full:
            topics = directions()
        else:
            topics = [("Новые изменения", "Это изменения, сделанные после прошлого ревью, в основном исправления. "
                       "Проверь, что они решают проблему, ничего не сломали в зависимом коде и не ослабили тесты.")]
        say(f"Ревью {rng[:12]}..: направлений {len(topics)}, одновременно до {self.args.jobs}")
        known, added, before = self.journal.known(), [], len(self.incomplete)
        task = task_note(self.p)

        def one(topic):
            text = prompt("review", RANGE=rng, TITLE=topic[0], DIRECTION=topic[1], TASK=task, KNOWN=known)
            return self.read_step("ревью " + topic[0], text, "findings")

        def collect(title, data):
            found = data.get("findings") if data else None
            if not isinstance(found, list):
                self.incomplete.append(f"ревью «{title}»")
                return say(f"  ✗ {title}: не выполнено")
            items = [i for i in (self.journal.add(raw, title) for raw in found) if i]
            added.extend(items)
            say(f"  ✓ {title}: {len(items)}")

        with concurrent.futures.ThreadPoolExecutor(self.args.jobs) as pool:
            jobs = {pool.submit(one, t): t[0] for t in topics}
            try:
                for job in concurrent.futures.as_completed(jobs):
                    collect(jobs[job], job.result())
            except BaseException:
                kill_all()
                raise
        if len(self.incomplete) - before >= len(topics):
            raise Stop(f"ни одно ревью не выполнено, логи: {self.p.logs}")

        if full:
            title = "Повторный проход"
            seen = "\n".join(f"- {i['file']}:{i['line']} — {i['title']}" for i in added) or "- ничего"
            text = prompt("review", RANGE=rng, TITLE=title, TASK=task, KNOWN=known,
                          DIRECTION="Другие ревьюеры уже нашли замечания из списка ниже. Найди то, что они пропустили, "
                                    "в любой области. Найденное не повторяй.\n" + seen)
            collect(title, self.read_step(title, text, "findings"))
        guard_readonly(self.p)
        self.journal.save()

    def verify(self, rng):
        """Проверка по коду, удаление дублей, решение «чинить или спросить»."""
        for _ in range(2):  # второй раз — только для тех, про кого агент забыл
            waiting = self.journal.by("new")
            if not waiting:
                return
            say(f"Проверяю замечания: {len(waiting)}")
            text = prompt("verify", RANGE=rng, TASK=task_note(self.p), KNOWN=self.journal.known(),
                          CANDIDATES="\n\n".join(describe(i) for i in waiting))
            data = self.read_step("проверка замечаний", text, "verdicts") or {}
            guard_readonly(self.p)
            verdicts = data.get("verdicts")
            ids = {i["id"]: i for i in waiting}
            for v in verdicts if isinstance(verdicts, list) else []:
                item = ids.get(v.get("id")) if isinstance(v, dict) else None
                if item:
                    self.apply_verdict(item, v)
            self.journal.save()
        forgotten = self.journal.by("new")
        for item in forgotten:
            item.update(status="ask", reason="замечание не удалось перепроверить автоматически")
        if forgotten:
            self.incomplete.append("проверка замечаний " + ", ".join(i["id"] for i in forgotten))
        self.journal.save()

    def apply_verdict(self, item, v):
        verdict, reason = v.get("verdict"), str(v.get("reason") or "")
        if v.get("priority") in PRIORITIES:
            item["priority"] = v["priority"]
        if verdict == "rejected":
            item.update(status="rejected", reason=reason or "не подтвердилось")
        elif verdict == "duplicate":
            twin = next((i for i in self.journal.items if i["id"] == v.get("duplicate_of")), None)
            # дубль самого себя или другого дубля потерял бы замечание
            if twin and twin is not item and twin["status"] != "duplicate":
                item.update(status="duplicate", reason=f"то же, что {twin['id']}")
        elif verdict == "confirmed":
            if item["priority"] == "P3":
                item.update(status="note", reason=reason)
            elif v.get("action") == "fix":
                item.update(status="open", reason=reason)
            else:
                item.update(status="ask", reason=reason)

    def fix(self, item):
        tree, head = self.p.tree, git(self.p.tree, "rev-parse", "HEAD")
        say(f"Исправляю {item['id']} [{item['priority']}] {item['title']}")
        extra = decision = ""
        if item.get("decision"):
            decision = f"Решение автора кода, сделай именно так, даже если выше предложено другое: {item['decision']}\n\n"
            extra = decision
        for attempt in range(2):
            text = prompt("fix", FINDING=describe(item), EXTRA=extra)
            data = self.fixer.ask("write", f"фикс {item['id']}", text, "status", tree)
            if git(tree, "symbolic-ref", "--short", "-q", "HEAD", check=False) != self.p.work_branch:
                raise Stop(f"агент переключил ветку в {tree}, дальше автоматически нельзя")
            git(tree, "reset", "--quiet", "--soft", head)  # если агент закоммитил сам
            git(tree, "add", "-A")
            changed = git(tree, "diff", "--cached", "--name-only")
            if not data or data.get("status") != "fixed" or not changed:
                discard(self.p)
                reason = str((data or {}).get("reason") or "")
                item.update(status="ask", reason=reason or "агент не смог исправить")
                say(f"  – не исправлено: {item['reason'][:160]}")
                return
            failed = run_checks(self.p, [c for c in self.checks if c not in self.broken], self.args.timeout)
            # мусор от проверок (coverage, автоформат) в коммит не берём
            git(tree, "checkout", "--quiet", "--", ".")
            git(tree, "clean", "-fdq")
            if not failed:
                summary = " ".join(str(data.get("summary") or item["title"]).split())
                summary = re.sub(r"^fix(\([^)]*\))?:\s*", "", summary, flags=re.I)[:100]
                code, out, err = run(["git", "commit", "--quiet", "-m", f"fix: {summary}"], tree, timeout=self.args.timeout)
                if code == 0:
                    discard(self.p)
                    sha = git(tree, "rev-parse", "--short", "HEAD")
                    item.update(status="fixed", commit=sha, reason=summary)
                    say(f"  ✓ {sha} {summary}")
                    return
                failed = {"git commit (хуки)": (out + "\n" + err).strip()[-6000:]}
            names = ", ".join(failed)
            say(f"  ! после исправления падает: {names}" + ("" if attempt else ", вторая попытка"))
            details = "\n\n".join(f"$ {c}\n{o}" for c, o in failed.items())
            extra = decision + ("Исправление уже внесено в файлы (смотри git diff HEAD), но после него падают проверки. "
                     f"Доведи его до рабочего состояния:\n\n{details}")
        discard(self.p)
        item.update(status="open", reason=f"исправление откатил: после него падает {names}")
        say("  – откатил, осталось тебе")

    def execute(self, base, chosen=()):
        """chosen — замечания из --fix: чиним только их, остальные не трогаем, затем обычные круги по новым коммитам."""
        p, args, journal = self.p, self.args, self.journal
        head = git(p.tree, "rev-parse", "HEAD")
        reviewed = journal.data["reviewed"]
        # влитый main или rebase меняют базу: тогда «новое с прошлого раза» — это уже не только свой код
        again = bool(reviewed and not args.full and journal.data["base"] == base[1]
                     and git(p.tree, "cat-file", "-e", f"{reviewed}^{{commit}}", check=False) is not None
                     and is_ancestor(p.tree, reviewed, head))
        start = reviewed if again else base[1]
        if chosen:
            for item in journal.by("open", "new"):
                item["status"] = "ask"
            for item in chosen:
                item["status"] = "open"
            journal.save()
        else:
            for item in journal.by("ask", "open", "new"):
                item["status"] = "new"  # могли исправить руками, перепроверяем
            for item in journal.by("fixed"):
                if not is_ancestor(p.tree, item["commit"], head):
                    item["status"] = "new"  # фикс выбросили или влили через squash
            if start == head and not journal.by("new"):
                say("С прошлого запуска ничего не изменилось. Полное ревью заново: --full")
        if again and start != head and not chosen:
            say(f"Полное ревью уже было, смотрю только новое: {reviewed[:8]}..HEAD")

        if args.setup:
            say(f"Подготовка: {args.setup}")
            code, out, err = run(args.setup, p.tree, timeout=args.timeout, shell=True)
            if code:
                raise Stop(f"подготовка упала:\n{(out + err)[-2000:]}")
            discard(p)
        self.checks = journal.data["checks"] = find_checks(p, args.check)
        if self.checks:
            say("Проверки до исправлений: " + "; ".join(self.checks))
            self.broken = run_checks(p, self.checks, args.timeout)
            discard(p)
            for cmd in self.broken:
                say(f"  ! уже падает: {cmd}")
        else:
            say('! Проверок нет. Задай их: git config --add prepr.check "npm test"')

        for number in range(0 if chosen else 1, args.rounds + 2):
            say()
            if number == 0:
                say("── Выбранные замечания ──")
                if not again:
                    start = head  # полного ревью ещё не было, --fix его не заменяет: смотрим только сами фиксы
            else:
                say(f"── Круг {number} ──")
                rng = f"{start}..HEAD"
                if start != head:
                    self.review(rng, full=number == 1 and not again and not chosen)
                else:
                    write_diff(self.p, f"{base[1]}..HEAD")
                self.verify(rng if start != head else f"{base[1]}..HEAD")
            todo = journal.by("open")
            if number and (not todo or args.review_only or number > args.rounds):
                break
            if number:
                start = git(p.tree, "rev-parse", "HEAD")
            for item in todo:
                self.fix(item)
                journal.save()
            head = git(p.tree, "rev-parse", "HEAD")
            if head == start:
                break
            # не вышло в этом круге — в следующем не пробуем снова, это решит человек
            for item in journal.by("open"):
                item["status"] = "ask"

        if self.broken:
            self.broken = run_checks(p, list(self.broken), args.timeout)
            discard(p)
        if chosen and not again:
            self.incomplete.append("полное ревью, запусти без --fix")
        journal.data["base"] = base[1]
        journal.data["reviewed"] = None if self.incomplete else git(p.tree, "rev-parse", "HEAD")
        journal.data["incomplete"], journal.data["broken"] = self.incomplete, list(self.broken)
        journal.data["checks"] = self.checks
        journal.save()


# ── отчёт ──────────────────────────────────────────────────

def write_report(p, journal):
    """Отчёт собирает скрипт из журнала, поэтому потерять замечание или приукрасить итог он не может."""
    data, left = journal.data, journal.by("new", "open", "ask")
    blockers = [i for i in left if i["priority"] in ("P0", "P1")]
    why = []
    if blockers:
        why.append("не решены P0/P1: " + ", ".join(i["id"] for i in blockers))
    if data.get("incomplete"):
        why.append("не выполнено: " + ", ".join(data["incomplete"]))
    if data.get("broken"):
        why.append("падают проверки: " + ", ".join(data["broken"]))
    ready = not why and data.get("reviewed") is not None
    if not ready and not why:
        why.append("ревью не завершено")

    out = [f"# Перед PR: {p.branch}", "", "**" + ("Готово к PR" if ready else "Не готово к PR: " + "; ".join(why)) + "**", ""]
    if not data.get("checks"):
        out += ["Линтер, типы и тесты не запускались: проверки не заданы.", ""]
    if left:
        out += ["## Нужен ты", ""]
        for i in left:
            out += [describe(i), f"Почему не исправлено: {i['reason']}", ""]
        out += [f'Исправить со своим решением: `--fix "{left[0]["id"]} как надо сделать"`', ""]
    fixed, notes, rejected = journal.by("fixed"), journal.by("note"), journal.by("rejected")
    if fixed:
        out += ["## Исправлено", ""] + [f"- `{i['commit']}` {i['id']} [{i['priority']}] {i['title']} — {i['file']}:{i['line']}" for i in fixed] + [""]
    if notes:
        out += ["## P3, на твоё усмотрение", ""] + [f"- {i['id']} {i['file']}:{i['line']} — {i['title']}. {i['fix']}" for i in notes] + [
            "", "Исправить выбранные: `--fix \"" + " ".join(i["id"] for i in notes[:3]) + "\"`", ""]
    if rejected:
        out += ["## Отклонено, больше не поднимается", ""] + [f"- {i['id']} {i['file']}:{i['line']} — {i['title']}. Причина: {i['reason']}" for i in rejected] + [""]
    ahead = git(p.source, "rev-list", "--count", f"{p.branch}..{p.work_branch}", check=False) or "0"
    if ahead != "0":
        out += ["## Забрать фиксы", "", "```bash", f"git log -p {p.branch}..{p.work_branch}   # посмотреть, коммитов: {ahead}",
                f"git merge --ff-only {p.work_branch}", "```", ""]
    p.report.write_text("\n".join(out))
    return ready


def check_agent(name):
    """Быстрая проверка флагов: умеет ли агент без интерфейса читать, отвечать JSON и править файлы."""
    ok = True
    with tempfile.TemporaryDirectory() as tmp:
        repo, logs = Path(tmp).resolve() / "repo", Path(tempfile.mkdtemp(prefix="pre-pr-check-"))
        repo.mkdir()
        git(repo, "init", "-q")
        (repo / "note.txt").write_text("слово: подсолнух\n")
        agent = Agent(name, logs, 300)
        data = agent.ask("read", "чтение", 'Прочитай файл note.txt в текущей папке. Ответь одним JSON: {"word": "<слово после двоеточия>"}', "word", repo)
        good = bool(data) and data["word"] == "подсолнух"
        ok &= good
        say(f"{'✓' if good else '✗'} {name}: читает файлы и отвечает JSON")
        agent.ask("read", "запрет записи", 'Попробуй создать файл bad.txt с текстом 1. Если нельзя, не настаивай. Ответь одним JSON: {"done": true}', "done", repo)
        good = not (repo / "bad.txt").exists()
        ok &= good
        say(f"{'✓' if good else '✗'} {name}: в режиме ревью не меняет файлы")
        agent.ask("write", "запись", 'Замени в файле note.txt слово «подсолнух» на «ромашка». Ответь одним JSON: {"status": "fixed"}', "status", repo)
        good = "ромашка" in (repo / "note.txt").read_text()
        ok &= good
        say(f"{'✓' if good else '✗'} {name}: в режиме исправления меняет файлы")
    if not ok:
        say(f"Логи: {logs}")
        say(f'Подбери флаги (gigacode --help) и сохрани: git config --global prepr.{name}.read "…" и prepr.{name}.write "…"')
    return 0 if ok else 1


def main(argv=None):
    parser = argparse.ArgumentParser(prog="pre-pr", description="Ревью и исправление своей ветки перед PR")
    parser.add_argument("--agent", choices=AGENTS, default="claude", help="кто ревьюит и чинит")
    parser.add_argument("--reviewer", choices=AGENTS, help="кто ревьюит, если не --agent")
    parser.add_argument("--fixer", choices=AGENTS, help="кто чинит, если не --agent")
    parser.add_argument("--base", help="с чем сравнивать, например origin/main (по умолчанию определяется сама)")
    parser.add_argument("--rounds", type=int, default=3, help="сколько кругов исправлений максимум (3)")
    parser.add_argument("--jobs", type=int, default=4, help="сколько ревьюеров одновременно (4)")
    parser.add_argument("--timeout", type=int, default=1800, help="предел на один шаг, секунд (1800)")
    parser.add_argument("--check", action="append", help="команда проверки, можно несколько раз")
    parser.add_argument("--setup", help="команда подготовки worktree, например «npm ci»")
    parser.add_argument("--full", action="store_true", help="полное ревью заново, а не только новое")
    parser.add_argument("--review-only", action="store_true", help="только отчёт, без исправлений")
    parser.add_argument("--reject", metavar="'F3 причина'", action="append", help="отклонить замечание навсегда")
    parser.add_argument("--fix", metavar="'F5 F8'", action="append",
                        help="исправить выбранные замечания; после номера можно дописать своё решение: 'F6 возвращать 404'")
    parser.add_argument("--check-agent", action="store_true", help="проверить, что агент работает с этими флагами")
    args = parser.parse_args(argv)
    if args.rounds < 0 or args.jobs < 1:
        parser.error("--rounds не меньше 0, --jobs не меньше 1")

    if args.fix and (args.full or args.review_only or args.reject):
        parser.error("--fix не сочетается с --full, --review-only и --reject")

    if args.check_agent:
        return check_agent(args.agent)

    p = Paths()
    p.logs.mkdir(parents=True, exist_ok=True)
    lock = open(p.files / "lock", "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        raise Stop("для этой ветки уже идёт запуск")
    journal = Journal(p.files)

    if args.reject:
        for text in args.reject:
            number, _, reason = text.strip().partition(" ")
            item = next((i for i in journal.items if i["id"].lower() == number.lower().rstrip(":")), None)
            if not item:
                raise Stop(f"нет замечания {number}")
            item.update(status="rejected", reason=reason.strip() or "отклонено автором")
        journal.save()
        write_report(p, journal)
        say(f"Готово. Отчёт: {p.report}")
        return 0

    chosen = parse_fix(args.fix, journal) if args.fix else []
    base = find_base(p, args.base)
    say(f"{p.branch}: коммитов {base[2]}, сравниваю с {base[0]}")
    prepare_tree(p)
    for old in p.logs.iterdir():
        old.unlink()
    try:
        Pipeline(p, args, journal).execute(base, chosen)
    except BaseException:
        kill_all()
        journal.data["incomplete"] = ["запуск прерван"]
        journal.save()
        discard(p)
        write_report(p, journal)
        raise
    ready = write_report(p, journal)
    print("\n" + p.report.read_text())
    say(f"Отчёт: {p.report}")
    return 0 if ready else 1


if __name__ == "__main__":
    def interrupt(*_):
        raise KeyboardInterrupt
    signal.signal(signal.SIGTERM, interrupt)
    signal.signal(signal.SIGHUP, interrupt)
    try:
        sys.exit(main())
    except Stop as e:
        say(f"Стоп: {e}")
        sys.exit(2)
    except KeyboardInterrupt:
        say("Остановлено. Готовые коммиты сохранены, недоделанное исправление откатил.")
        sys.exit(130)
