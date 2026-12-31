# Конспект: docker

## docker compose: основные команды

_2026-12-30_

Запуск и отладка проекта из нескольких контейнеров. Команды выполнять из папки с `docker-compose.yml`; `auth` и `postgres` здесь имена сервисов из этого файла.

```bash
# Запуск и остановка
docker compose up -d --build      # собрать образы и запустить всё в фоне
docker compose stop auth          # остановить один сервис
docker compose up -d auth         # запустить его снова
docker compose down               # удалить контейнеры, данные в volumes останутся

# Что происходит
docker compose ps -a              # сервисы проекта и их состояние
docker ps -a                      # контейнеры всех проектов
docker compose logs -f auth       # логи в реальном времени, выход Ctrl+C
docker compose logs --tail 50 auth  # последние 50 строк

# Команды внутри контейнера
docker compose exec auth sh       # терминал в работающем контейнере
docker compose exec postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"'  # консоль БД

# Миграции Alembic
docker compose build auth                             # взять свежий код
docker compose run --rm auth alembic upgrade head     # применить
docker compose run --rm auth alembic downgrade -1     # откатить последнюю

# Место на диске
docker system df                  # сколько занято
docker image prune                # удалить образы без имени от старых сборок
```

**Почему именно так:**
- `exec` работает только в запущенном контейнере. `run --rm` создаёт отдельный и потом удаляет его, поэтому подходит, когда сервис падает при старте.
- `build` перед миграцией: если код копируется в образ (`COPY src .`), без пересборки контейнер не увидит новые файлы.
- `$POSTGRES_USER` в одинарных кавычках: значение берётся внутри контейнера, а не на своём компьютере.

**Подводные камни:**
- `docker compose down -v` удаляет и volumes, то есть **все данные базы**.
- Статус `Restarting` значит, что сервис падает при старте: причину смотреть в `logs`.
- `port is already allocated`: порт занят, часто контейнером другого проекта. Найти его через `docker ps`.
- После правки `.env` нужен `docker compose up -d`: `restart` новые значения не подхватит.
