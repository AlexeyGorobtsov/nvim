#!/usr/bin/env python3
"""Выполнение задания маленькими шагами.

Каждый шаг — отдельный запуск агента с пустым контекстом (то же, что /clear), поэтому размер
задания не упирается в окно контекста. Память между шагами — task.json, его ведёт скрипт.

  задание -> план -> проверка плана -> СТОП: план читаешь ты
  -> шаг -> линтер и тесты -> коммит -> следующий шаг -> ...
  -> приёмка по заданию, недоделанное добавляется новыми шагами -> pre-pr.py

Всё происходит в отдельном worktree на ветке ai-task/<твоя-ветка>:
  <папка проекта>/../.reviews/<проект>/ai-task__<ветка>         код
  <папка проекта>/../.reviews/<проект>/ai-task__<ветка>.files   task.md, plan.md, result.md, логи

Агенты, их флаги, проверки проекта и работа с worktree — общие с pre-pr.py.
"""
import argparse
import fcntl
import importlib
import json
import os
import re
import shlex
import signal
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True  # чтобы рядом не появлялась папка __pycache__
prepr = importlib.import_module("pre-pr")  # лежит рядом; обычный import не умеет имена с дефисом
Stop, say, git, is_ancestor, prompt = prepr.Stop, prepr.say, prepr.git, prepr.is_ancestor, prepr.prompt

READY, NEED_YOU, PLAN, QUESTIONS = 0, 1, 3, 4  # коды выхода, по ним nvim решает, что открыть; 2 — ошибка
ATTEMPTS = 3    # сколько раз агент чинит свой шаг, если падают проверки
MAX_DEPTH = 2   # сколько раз подряд шаг может делиться сам, дальше решает человек
MARKS = {"todo": " ", "done": "x", "skipped": "-"}
QUESTIONS_TITLE = "## Вопросы агента"
HINT = """<!--
Прочитай план и запусти ещё раз, чтобы он начал выполняться. До запуска несделанные шаги можно менять как угодно:
переписать, удалить, переставить, добавить свой (## [ ] Название), пропустить (## [-] …).
Строка «Проверить: `команда`» — скрипт сам запустит команду после этого шага. Запуская план, ты разрешаешь все такие
команды: ненужную строку удали, свою можно дописать.
Изменилось само задание — правь task.md, оставшиеся шаги спланируются заново.
-->"""


# ── задание, состояние, план ───────────────────────────────

def as_text(value):
    """Модели вместо строки иногда возвращают список."""
    if isinstance(value, list):
        return "\n".join(f"- {as_text(v)}" for v in value)
    return "" if value is None else str(value).strip()


def as_context(value):
    return re.sub(r"\A(?:- )?#+ *Общее\s*", "", as_text(value))  # заголовок добавляет скрипт


def one_line(value, limit=300):
    return " ".join(as_text(value).split())[:limit]


def read_task(p):
    text = p.task.read_text() if p.task.exists() else ""
    return re.sub(r"\A\s*<!--.*?-->", "", text, flags=re.S).strip()  # подсказка из шаблона


def new_state():
    return {"task": "", "start": None, "context": "", "steps": [], "next": 1, "wip": None,
            "broken": [], "accepted": False, "requirements": [],
            "shown": [], "approved": []}  # команды «Проверить»: показанные человеку и разрешённые им


def commands(step):
    """Команды из строк «Проверить: `…`». Человек может написать и без кавычек."""
    found = []
    for line in re.findall(r"^Проверить:[ \t]*(\S.*?)[ \t]*$", step["body"], re.M):
        found += [c.strip() for c in re.findall(r"`([^`]+)`", line)] or [line]
    return found


def command_lines(cmds):
    return "\n".join(f"Проверить: `{c}`" for c in cmds)


def parse_steps(raw, depth=0):
    steps = []
    for r in raw if isinstance(raw, list) else []:
        if not isinstance(r, dict) or not one_line(r.get("title")):
            continue
        files = r.get("files") or []
        files = ", ".join(f"`{one_line(f)}`" for f in (files if isinstance(files, list) else [files]))
        body = [f"Файлы: {files}" if files else "", as_text(r.get("todo")),
                f"Готово, когда: {as_text(r.get('done'))}" if r.get("done") else ""]
        # командой считается только то, что агент назвал командой, а не похожая строка в описании
        body = [re.sub(r"^Проверить:", "- Проверить:", part, flags=re.M) for part in body]
        check = r.get("check") or []
        check = [one_line(c, 2000).strip("` ") for c in (check if isinstance(check, list) else [check])]
        body.append(command_lines(c for c in check if c and "`" not in c))
        steps.append({"id": "", "title": one_line(r["title"], 120), "body": "\n\n".join(filter(None, body)),
                      "status": "todo", "depth": depth, "commit": "", "notes": "", "reason": "", "passed": []})
    return steps


def read_size(p, step):
    """Сколько тысяч токенов занимают файлы шага. 3 байта на токен — оценка с запасом."""
    line = re.search(r"^Файлы:(.*)$", step["body"], re.M)
    files = [p.tree / name for name in re.findall(r"`([^`]+)`", line.group(1))] if line else []
    return sum(f.stat().st_size for f in files if f.is_file()) // 3000


def render_steps(p, steps, limit, approved=None):
    out = []
    for s in steps:
        out += [f"## [{MARKS[s['status']]}] {s['id'] + '. ' if s['id'] else ''}{s['title']}", ""]
        if s["body"]:
            out += [s["body"], ""]
        size = read_size(p, s) if s["status"] == "todo" else 0
        if size > limit:
            out += [f"> Большой шаг: в этих файлах примерно {size} тыс. токенов", ""]
        if s["status"] == "todo" and approved is not None and set(commands(s)) - set(approved):
            out += ["> Новая команда: следующий запуск её разрешит. Не нужна — удали строку «Проверить»", ""]
        if s["reason"]:
            out += [f"> {'Остановился' if s['status'] == 'todo' else 'Итог'}: {one_line(s['reason'], 1000)}", ""]
    return "\n".join(out)


def short_list(steps, current=None):
    """Список шагов для агента: названия всех, заметки сделанных и какие команды у них прошли."""
    names = {"todo": "ещё не сделан", "done": "сделан", "skipped": "пропущен"}
    lines = []
    for s in steps:
        lines.append(f"- {s['id']} ({'твой шаг' if s is current else names[s['status']]}): {s['title']}")
        if s["status"] == "done" and s["notes"]:
            lines.append("  " + s["notes"].replace("\n", "\n  "))
        if s.get("passed"):
            lines.append("  Скрипт запустил, прошло: " + ", ".join(f"`{c}`" for c in s["passed"]))
    return "\n".join(lines)


class Task:
    def __init__(self, p, args):
        self.p, self.args = p, args
        self.limit = args.context // 4  # на чтение кода; остальное — промпт, поиск, правки и починка
        self.state_file = p.files / "task.json"
        self.state = new_state()
        if self.state_file.exists():
            self.state.update(json.loads(self.state_file.read_text()))
        self.checks = None  # узнаем перед первым шагом
        self.worker = prepr.Agent(args.agent, p.logs, args.timeout)
        self.reader = prepr.Agent(args.reviewer or args.agent, p.logs, args.timeout)
        # логи прошлых запусков остаются: задание может выполняться в несколько заходов
        self.worker.count = self.reader.count = len(list(p.logs.glob("*.log")))

    def save(self):
        tmp = self.state_file.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.state, ensure_ascii=False, indent=2))
        tmp.replace(self.state_file)

    def todo(self):
        return [s for s in self.state["steps"] if s["status"] == "todo"]

    def number(self, steps):
        for s in steps:
            s["id"] = f"S{self.state['next']}"
            self.state["next"] += 1
        return steps

    # ── plan.md ────────────────────────────────────────────

    def write_plan(self):
        st = self.state
        out = [f"# План: {self.p.branch}", "", HINT, ""]
        if st["context"]:
            out += ["## Общее", "", st["context"], ""]
        self.p.plan.write_text("\n".join(out) + "\n" + render_steps(self.p, st["steps"], self.limit, st["approved"]))

    def read_plan(self):
        """Правки человека в plan.md. Сделанные шаги берутся из состояния, их изменить нельзя."""
        if not self.p.plan.exists():
            return
        st, steps = self.state, []
        known = {s["id"]: s for s in st["steps"]}
        from_agent = {c for s in st["steps"] for c in commands(s)}
        for part in re.split(r"^## (?=\[.?\]|Общее\s*$)", self.p.plan.read_text(), flags=re.M)[1:]:
            head, _, body = part.partition("\n")
            body = re.sub(r"^> (?:Большой шаг|Новая команда|Остановился|Итог): .*\n?", "", body, flags=re.M).strip()
            m = re.match(r"\[(.?)\]\s*(?:(S\d+)\.\s*)?(.*)", head)
            if not m:
                st["context"] = body
                continue
            step = known.pop(m.group(2), None)
            if not step:
                step = self.number(parse_steps([{"title": m.group(3) or "Без названия"}]))[0]
            if step["status"] != "done":
                step.update(title=m.group(3).strip() or step["title"], body=body,
                            status="todo" if m.group(1) in ("", " ") else "skipped")
            steps.append(step)
        st["steps"] = [s for s in known.values() if s["status"] == "done"] + steps
        # разрешено то, что человек видел в плане или дописал сам; остальное do_step покажет ему и подождёт
        in_plan = {c for s in self.todo() for c in commands(s)}
        st["approved"] = sorted(set(st["approved"]) | {c for c in in_plan if c in st["shown"] or c not in from_agent})
        self.save()

    def show_commands(self):
        """Скрипт остановился, человек сейчас читает план: следующий запуск разрешит команды из него."""
        st = self.state
        st["shown"] = list(dict.fromkeys(c for s in self.todo() for c in commands(s)))
        self.save()
        for cmd in st["shown"]:
            if cmd not in st["approved"]:
                say(f"Следующий запуск разрешит команду: {cmd}")

    # ── worktree ───────────────────────────────────────────

    def open(self):
        p, st = self.p, self.state
        prepr.open_tree(p)
        dirty = git(p.tree, "status", "--porcelain")
        if dirty and not st["wip"]:
            raise Stop(f"в {p.tree} есть незакоммиченные правки. Если они нужны, закоммить их там же:\n{dirty}")
        if not dirty and is_ancestor(p.tree, "HEAD", p.branch):
            git(p.tree, "merge", "--quiet", "--ff-only", p.branch)
        prepr.fill_tree(p)
        if not st["wip"] and all(s["status"] == "todo" for s in st["steps"]):
            st["start"] = git(p.tree, "rev-parse", "HEAD")
        self.save()

    def shelve(self):
        """Начатый шаг убрали из плана: его правки — в файл, папку — к последнему коммиту."""
        p, wip = self.p, self.state["wip"]
        self.state["wip"] = None
        if git(p.tree, "status", "--porcelain"):
            patch = p.files / f"{wip}-{time.strftime('%m%d-%H%M%S')}.patch"
            git(p.tree, "add", "-A")
            git(p.tree, "diff", "--cached", "--binary", f"--output={patch}", "HEAD")
            prepr.discard(p)
            say(f"Незаконченные правки {wip} убрал в {patch}")
        self.save()

    def forget_finished(self, text):
        """Прошлое задание забрали к себе, а в task.md уже новое: начинаем с чистого листа."""
        p, st = self.p, self.state
        if not st["steps"]:
            return
        exists = git(p.source, "rev-parse", "--verify", "-q", f"refs/heads/{p.work_branch}", check=False)
        merged = exists and not self.todo() and is_ancestor(p.source, p.work_branch, p.branch)
        if exists and not (merged and text != st["task"]):
            return
        old = p.files / "archive" / time.strftime("%Y-%m-%d-%H%M%S")
        old.mkdir(parents=True)
        for path in list(p.files.iterdir()):
            if path.name not in ("archive", "task.md", "task.lock"):
                path.rename(old / path.name)
        p.logs.mkdir()
        self.state = new_state()
        self.worker.count = self.reader.count = 0
        say(f"Новое задание. Прошлое убрал в {old}")

    # ── планирование ───────────────────────────────────────

    def ask_reader(self, step, name, key, **values):
        data = self.reader.ask("read", step, prompt(name, **values), key, self.p.tree)
        prepr.guard_readonly(self.p)
        return data

    def make_plan(self, text):
        p, st = self.p, self.state
        self.shelve()
        kept = [s for s in st["steps"] if s["status"] != "todo"]
        done = ("Часть задания уже выполнена. Эти шаги не повторяй, спланируй только то, что осталось:\n\n"
                + short_list(kept)) if kept else ""
        checks = ", ".join(f"`{c}`" for c in prepr.find_checks(p, self.args.check)) or "ничего, проверки не заданы"
        common = {"TASK": text, "DONE": done, "CHECKS": checks, "READ": str(self.limit), "LINES": str(self.limit * 80)}
        say("Составляю план" + (" для оставшегося" if kept else ""))
        data = self.ask_reader("план", "task-plan", "steps", **common)
        if data is None:
            raise Stop(f"план не составлен, логи: {p.logs}")
        steps, context = parse_steps(data.get("steps")), as_context(data.get("context"))
        questions = [one_line(q, 1000) for q in data.get("questions") or [] if one_line(q)] \
            if isinstance(data.get("questions"), list) else []
        if questions and not (steps and QUESTIONS_TITLE in text):
            self.write_questions(questions)
            return QUESTIONS
        if not steps and not kept:
            raise Stop(f"агент вернул пустой план, логи: {p.logs}")

        if len(steps) > 1 or any(read_size(p, s) > self.limit for s in steps):
            say(f"Проверяю план, шагов: {len(steps)}")
            plan = f"## Общее\n\n{context}\n\n" + render_steps(p, steps, self.limit)
            checked = self.ask_reader("проверка плана", "task-check", "steps", PLAN=plan, **common)
            better = parse_steps((checked or {}).get("steps"))
            if checked is None:
                say("  ! проверка не выполнена, читай план внимательнее")
            elif better:
                steps, context = better, as_context(checked.get("context")) or context
                for problem in checked.get("problems") if isinstance(checked.get("problems"), list) else []:
                    say(f"  исправлено: {one_line(problem)}")

        st.update(task=text, context=context, steps=kept + self.number(steps), accepted=False, requirements=[])
        self.save()
        self.write_plan()
        say(f"План готов, шагов: {len(steps)}. {p.plan}")
        return None

    def write_questions(self, questions):
        lines = [f"{i}. {q}\n   Ответ: \n" for i, q in enumerate(questions, 1)]
        text = self.p.task.read_text().rstrip()
        self.p.task.write_text(
            f"{text}\n\n{QUESTIONS_TITLE}\n\nВпиши ответы и запусти ещё раз. Где ответа нет, агент решит сам.\n"
            f"Попросили установить пакет — сделай это и коммит в папке {self.p.tree}\n\n" + "\n".join(lines))
        say(f"Перед планом нужны ответы, вопросов: {len(questions)}. {self.p.task}")

    # ── шаги ───────────────────────────────────────────────

    def baseline(self):
        """Что падало ещё до нас, в шагах не проверяем."""
        p, args, st = self.p, self.args, self.state
        clean = not git(p.tree, "status", "--porcelain")
        if args.setup and clean:
            say(f"Подготовка: {args.setup}")
            code, out, err = prepr.run(args.setup, p.tree, timeout=args.timeout, shell=True)
            if code:
                raise Stop(f"подготовка упала:\n{(out + err)[-2000:]}")
            prepr.discard(p)
        self.checks = prepr.find_checks(p, args.check)
        if not self.checks:
            return say('! Проверок нет. Задай их: git config --add prepr.check "npm test"')
        if clean:  # иначе в папке начатый шаг, помним прошлый результат
            say("Проверки до начала: " + "; ".join(self.checks))
            st["broken"] = list(prepr.run_checks(p, self.checks, args.timeout))
            prepr.discard(p)
            self.save()
        for cmd in st["broken"]:
            say(f"  ! уже падает: {cmd}")

    def halt(self, step, reason):
        step["reason"] = reason
        self.save()
        say(f"  – остановился: {reason[:300]}")
        return False

    def finish(self, step, **values):
        step.update(status="done", **values)
        self.state["wip"] = None
        self.save()
        return True

    def commit(self, message):
        """Возвращает вывод хуков, если они не пропустили коммит."""
        code, out, err = prepr.run(["git", "commit", "--quiet", "-m", message], self.p.tree, timeout=self.args.timeout)
        return (out + "\n" + err).strip()[-6000:] if code else None

    def check_step(self, step, changed, rest):
        """Проверки проекта, затем команды самого шага. Возвращает {команда: хвост вывода} для упавших."""
        usual = [c for c in self.checks or [] if c not in self.state["broken"]]
        own = [] if rest else [c for c in commands(step) if c not in usual]  # шаг не закончен — проверит последняя часть
        failed = prepr.run_checks(self.p, usual, self.args.timeout) if changed else {}
        if own and not failed:
            say("  запускаю: " + "; ".join(own))
            failed = prepr.run_checks(self.p, own, self.args.timeout)
        # мусор от проверок (coverage, автоформат, отчёты) в коммит не берём
        git(self.p.tree, "checkout", "--quiet", "--", ".")
        git(self.p.tree, "clean", "-fdq")
        return failed

    def do_step(self, step):
        """True — можно идти дальше. False — нужен человек, правки остаются в папке до следующего запуска."""
        p, st, tree = self.p, self.state, self.p.tree
        if set(commands(step)) - set(st["approved"]):
            say(f"{step['id']} {step['title']}")
            say("  – остановился: в этом шаге есть команда, которую ты ещё не видел")
            return False
        if st["wip"] != step["id"]:
            self.shelve()
        extra = f"В прошлый раз работа над шагом остановилась: {step['reason']}" if step["reason"] else ""
        st["wip"], step["reason"] = step["id"], ""
        self.save()
        position = st["steps"].index(step)
        say(f"{step['id']} ({position + 1} из {len(st['steps'])}) {step['title']}")
        head, problem = git(tree, "rev-parse", "HEAD"), ""

        for attempt in range(ATTEMPTS):
            if attempt:
                say(f"  ! {problem}, попытка {attempt + 1} из {ATTEMPTS}")
            text = prompt("task-step", TASK=st["task"], CONTEXT=st["context"] or "—", TITLE=step["title"],
                          PLAN=short_list(st["steps"], step), STEP=step["body"], EXTRA=extra,
                          LOG=git(tree, "log", "--format=- %s", "-8"))
            data = self.worker.ask("write", f"{step['id']} {step['title'][:40]}", text, "status", tree)
            if git(tree, "symbolic-ref", "--short", "-q", "HEAD", check=False) != p.work_branch:
                raise Stop(f"агент переключил ветку в {tree}, дальше автоматически нельзя")
            git(tree, "reset", "--quiet", "--soft", head)  # если агент закоммитил сам
            git(tree, "add", "-A")
            if data is None:
                raise Stop(f"агент не ответил на шаге {step['id']} (лимит, сеть или время). Сделанное сохранено, "
                           "запусти ещё раз — продолжу с этого места")
            reason, notes = one_line(data.get("reason"), 1000), as_text(data.get("notes"))[:1500]
            if data.get("status") == "blocked":
                return self.halt(step, reason or "агент просит помощи, но не объяснил какой")

            changed = git(tree, "diff", "--cached", "--name-only")
            rest = parse_steps(data.get("rest"), step["depth"] + 1)
            if not changed and not rest and data.get("status") != "already":
                problem = "агент ответил «готово», но файлы не изменил"
                extra = ("Ты уже отвечал, что шаг сделан, но ни один файл не изменился. Сделай правки в файлах. "
                         "Если всё уже есть в коде, верни status already, если мешает что-то — blocked.")
                continue

            sha, failed = "", self.check_step(step, changed, rest)
            if changed and not failed:
                hooks = self.commit(one_line(data.get("summary"), 100) or step["title"])
                failed = {"git commit (хуки)": hooks} if hooks is not None else {}
            if failed:
                problem = "падает: " + ", ".join(failed)
                extra = (("Правки по этому шагу уже внесены (смотри git diff HEAD), но падают проверки. " if changed else
                          "Ты ответил, что всё уже есть в коде, но проверка этого шага падает. ")
                         + "Доведи шаг до рабочего состояния. Если дело не в коде (не установлен браузер, занят порт, "
                         "нет доступа), код не подгоняй, верни blocked и напиши, что нужно сделать человеку.\n\n"
                         + "\n\n".join(f"$ {c}\n{o}" for c, o in failed.items()))
                continue
            if changed:
                prepr.discard(p)
                sha = git(tree, "rev-parse", "--short", "HEAD")
                say(f"  ✓ {sha} {git(tree, 'log', '-1', '--format=%s')}")

            if rest:
                late = [c for c in commands(step) if c not in commands(rest[-1])]
                rest[-1]["body"] += "\n\n" + command_lines(late) if late else ""
                st["steps"][position + 1:position + 1] = self.number(rest)
                ids = ", ".join(s["id"] for s in rest)
                say(f"  шаг оказался большим, остаток: {ids}")
                self.finish(step, commit=sha, notes=f"{notes}\nостаток в {ids}".strip(), reason=f"остаток в {ids}")
                if step["depth"] >= MAX_DEPTH:
                    return self.halt(rest[0], "шаг делится уже несколько раз подряд, посмотри, не ошибка ли это в плане")
                return True
            if not changed:
                say("  ✓ уже сделано раньше")
                return self.finish(step, notes=notes, passed=commands(step), reason=reason or "уже было в коде")
            return self.finish(step, commit=sha, notes=notes, passed=commands(step))
        return self.halt(step, f"{problem}, попыток: {ATTEMPTS}")

    def run_steps(self):
        if self.todo():
            self.state["accepted"] = False
            if self.checks is None:
                self.baseline()
        while self.todo():
            ok = self.do_step(self.todo()[0])
            self.write_plan()
            if not ok:
                return False
        return True

    # ── приёмка, ревью, итог ───────────────────────────────

    def has_commits(self):
        return git(self.p.tree, "rev-parse", "HEAD") != self.state["start"]

    def accept(self):
        """Сверяет код с заданием. Возвращает шаги, которые доделают невыполненное."""
        st, rng = self.state, f"{self.state['start']}..HEAD"
        say("Приёмка: сверяю код с заданием")
        prepr.write_diff(self.p, rng)
        checks = [c for c in prepr.find_checks(self.p, self.args.check) if c not in st["broken"]]
        data = self.ask_reader("приёмка", "task-accept", "requirements",
                               CHECKS=", ".join(f"`{c}`" for c in checks) or "нет, проверки не заданы",
                               TASK=st["task"], PLAN=short_list(st["steps"]), RANGE=rng)
        found = data.get("requirements") if data else None
        found = [r for r in found if isinstance(r, dict) and r.get("text")] if isinstance(found, list) else []
        if not found:
            raise Stop("приёмка не выполнена, шаги сохранены. Запусти ещё раз")
        st["requirements"] = [{"text": one_line(r["text"]), "ok": r.get("ok") is True, "where": one_line(r.get("where"))}
                              for r in found]
        bad = [r for r in st["requirements"] if not r["ok"]]
        say(f"  выполнено {len(found) - len(bad)} из {len(found)}")
        for r in bad:
            say(f"  ✗ {r['text']}: {r['where']}")
        st["accepted"] = not bad  # с невыполненным следующий запуск проверит заново
        self.save()
        return parse_steps(data.get("steps")) if bad else []

    def review(self, extra=()):
        """pre-pr.py видит, что запущен в worktree задания, и работает прямо в нём."""
        args = self.args
        argv = ["--agent", args.agent, "--base", self.state["start"], "--timeout", str(args.timeout), *extra]
        if args.reviewer:
            argv += ["--reviewer", args.reviewer]
        for cmd in args.check or []:
            argv += ["--check", cmd]
        say()
        say("── Ревью и исправления: pre-pr ──")
        os.chdir(self.p.tree)
        prepr.main(argv)

    def write_result(self):
        p, st = self.p, self.state
        out, why = [], []
        bad = [r for r in st["requirements"] if not r["ok"]]
        if bad:
            why.append(f"не выполнено требований: {len(bad)}")
        os.chdir(p.tree)
        inner = prepr.Paths()
        report = ""
        if inner.report.exists() and not self.args.no_review:
            if not prepr.write_report(inner, prepr.Journal(inner.files)):  # после слияний и --reject итог мог измениться
                why.append("есть замечания после ревью")
            report = re.sub(r"^#", "##", inner.report.read_text(), flags=re.M)
        elif self.has_commits():
            why.append("ревью не запускалось")

        out += [f"# Задание: {p.branch}", "", "**" + ("Нужен ты: " + "; ".join(why) if why else "Готово") + "**", ""]
        out += ["## Требования", ""]
        out += [f"- {'✓' if r['ok'] else '✗'} {r['text']} — {r['where']}" for r in st["requirements"]] + [""]
        out += ["## Шаги", ""]
        for s in st["steps"]:
            tail = f" ({s['reason']})" if s["reason"] else ""
            out.append(f"- {'`' + s['commit'] + '`' if s['commit'] else '–'} {s['id']}. {s['title']}{tail}")
        out.append("")
        ahead = git(p.source, "rev-list", "--count", f"{p.branch}..{p.work_branch}")
        if ahead != "0":
            straight = is_ancestor(p.source, p.branch, p.work_branch)
            out += ["## Забрать к себе", "", "```bash", f"git log -p {p.branch}..{p.work_branch}   # посмотреть, коммитов: {ahead}",
                    f"git merge {'--ff-only ' if straight else ''}{p.work_branch}", "```", ""]
        p.result.write_text("\n".join(out) + ("\n" + report if report else ""))
        return NEED_YOU if why else READY

    def execute(self):
        p, args, st = self.p, self.args, self.state
        if args.fix or args.reject:
            if not st["steps"] or self.todo():
                raise Stop("--fix и --reject работают, когда все шаги сделаны")
            self.open()
            self.review([a for f in args.fix or [] for a in ("--fix", f)] + [a for r in args.reject or [] for a in ("--reject", r)])
            return self.write_result()

        text = read_task(p)
        if not text:
            raise Stop(f"задание пустое. Напиши его в {p.task} или передай текстом: task.py \"что сделать\"")
        self.forget_finished(text)
        st = self.state
        self.open()
        if st["steps"] and text == st["task"] and not args.replan:
            self.read_plan()
        else:
            code = self.make_plan(text)
            if code or not args.yes:
                return code or PLAN
        for number in range(args.rounds + 1):
            if not self.run_steps():
                return PLAN
            if st["accepted"] or not self.has_commits():
                break
            missing = self.accept()
            if not missing:
                break
            st["steps"] += self.number(missing)
            self.save()
            self.write_plan()
            if number == args.rounds:
                say(f"После {number + 1} приёмок ещё не всё сделано. Оставшееся добавил в план: {p.plan}")
                return PLAN
            say(f"Доделываю, новых шагов: {len(missing)}")
        self.write_plan()
        if not args.no_review and self.has_commits():
            self.review()
        return self.write_result()


def main():
    parser = argparse.ArgumentParser(prog="task", description="Выполнение задания маленькими шагами")
    parser.add_argument("text", nargs="?", help="задание; без него — продолжить с того места, где остановились")
    parser.add_argument("--agent", choices=prepr.AGENTS, default="claude", help="кто планирует и пишет код")
    parser.add_argument("--reviewer", choices=prepr.AGENTS, help="кто планирует, принимает и ревьюит, если не --agent")
    parser.add_argument("--yes", action="store_true", help="не останавливаться, чтобы ты прочитал план; на командах «Проверить» остановится всё равно")
    parser.add_argument("--replan", action="store_true", help="спланировать оставшееся заново")
    parser.add_argument("--no-review", action="store_true", help="не запускать pre-pr в конце")
    parser.add_argument("--context", type=int, default=256, help="окно контекста агента, тыс. токенов (256)")
    parser.add_argument("--rounds", type=int, default=2, help="сколько раз доделывать после приёмки (2)")
    parser.add_argument("--timeout", type=int, default=1800, help="предел на один запуск агента, секунд (1800)")
    parser.add_argument("--check", action="append", help="команда проверки, можно несколько раз")
    parser.add_argument("--setup", help="команда подготовки worktree, например «npm ci»")
    parser.add_argument("--fix", metavar="'F5 F8'", action="append", help="исправить замечания из итога, как в pre-pr")
    parser.add_argument("--reject", metavar="'F3 причина'", action="append", help="отклонить замечание, как в pre-pr")
    args = parser.parse_args()
    if args.context < 16 or args.rounds < 0:
        parser.error("--context не меньше 16, --rounds не меньше 0")
    if (args.fix or args.reject) and (args.text or args.replan):
        parser.error("--fix и --reject не сочетаются с текстом задания и --replan")

    p = prepr.Paths(prepr.TASK_PREFIX)
    p.task, p.plan, p.result, p.logs = (p.files / n for n in ("task.md", "plan.md", "result.md", "task-logs"))
    p.logs.mkdir(parents=True, exist_ok=True)
    lock = open(p.files / "task.lock", "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        raise Stop("для этой ветки задание уже выполняется")
    if args.text:
        p.task.write_text(args.text.strip() + "\n")
    if git(p.source, "status", "--porcelain"):
        say("! В твоей папке есть незакоммиченное, агент этого не увидит")

    task = Task(p, args)
    code = task.execute()
    say()
    again = f"python3 {shlex.quote(sys.argv[0])} --agent {args.agent}"
    if code == QUESTIONS:
        say(f"Ответь на вопросы в {p.task} и запусти ещё раз: {again}")
    elif code == PLAN:
        say(f"Посмотри план: {p.plan}")
        task.show_commands()
        say(f"Дальше: {again}")
    else:
        say(f"{'Готово' if code == READY else 'Закончено, нужен ты'}. Итог: {p.result}")
    return code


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
        prepr.kill_all()
        say("Остановлено. Сделанные шаги сохранены, запусти ещё раз — продолжу с этого места.")
        sys.exit(130)
