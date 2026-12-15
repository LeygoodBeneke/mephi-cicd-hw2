# mephi-cicd-hw2 — Docker multistage + GHCR

Java-приложение **temp-converter** (конвертер температур, из ДЗ №1) упаковано в
Docker-образ многоэтапной сборкой (multistage build) и автоматически
публикуется в GitHub Container Registry (GHCR) через GitHub Actions.

## Структура

```
Dockerfile                  — multistage build (build + runtime)
.github/workflows/ci-cd.yml — pipeline: build → deploy → docker (push в GHCR)
pom.xml                     — Maven-проект (Java 17)
src/                        — исходники и тесты
```

## Dockerfile (multistage)

* **build-stage** — образ `maven:3.9-eclipse-temurin-17`: внутри Docker
  выполняется `mvn clean package` (сборка + юнит-тесты).
* **runtime-stage** — образ `eclipse-temurin:17-jre-alpine`: попадает только
  собранный jar. Исходный код, Maven и JDK в финальный образ **не** входят.
  Контейнер работает от непривилегированного пользователя.
* Команда запуска определена через `ENTRYPOINT ["java", "-jar", "app.jar"]`.

## Pipeline

Добавлен job `docker` в существующий workflow из ДЗ №1
(`.github/workflows/ci-cd.yml`). Триггеры: `push` и `pull_request`
(job `docker` выполняется только на `push`).

Используемые actions: `actions/checkout`, `actions/setup-java`,
`actions/upload-artifact`, `actions/download-artifact`, `docker/setup-buildx-action`,
`docker/login-action` (логин в GHCR через встроенный `GITHUB_TOKEN`).

Тегирование выполняется отдельным шагом, публикация — отдельным шагом
(`docker push`). Теги:

| тег | когда |
|-----|-------|
| `<версия из pom.xml>` (напр. `1.0.0`) | push в `main` |
| `<версия>-sha-<7 символов коммита>` (напр. `1.0.0-sha-abc1234`) | каждый push |
| `latest` | push в `main` |

## Локальная сборка и запуск

```bash
docker build -t temp-converter:local .
docker run --rm temp-converter:local 100 C F
# 100.00 C = 212.00 F
```

## Запуск опубликованного образа из GHCR

```bash
docker pull ghcr.io/<owner>/<repo>:latest
docker run --rm ghcr.io/<owner>/<repo>:latest 36.6 C F
# 36.60 C = 97.88 F
```

Для публичного образа логин не требуется. Если пакет приватный:

```bash
echo "<github-pat-with-read:packages>" | docker login ghcr.io -u <username> --password-stdin
```

Примеры проверки:

```bash
docker run --rm ghcr.io/<owner>/<repo>:latest 100 C F   # 100.00 C = 212.00 F
docker run --rm ghcr.io/<owner>/<repo>:latest 0 K C     # 0.00 K = -273.15 C
```
