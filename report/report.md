# Отчёт по домашнему заданию №2 — Docker и CI/CD

**Задание:** упаковать Java-приложение в Docker-образ (multistage build) и настроить автоматическую сборку, тегирование и публикацию образа в Docker Registry через GitHub Actions.

## 1. Выбранный проект

Продолжен проект из домашнего задания №1 — **temp-converter**: консольное Java-приложение (Maven, Java 17) для конвертации температур между шкалами Цельсия, Фаренгейта и Кельвина. Приложение собирается в исполняемый jar (`mvn package`), запускается командой:

```
java -jar temp-converter.jar <value> <from: C|F|K> <to: C|F|K>
```

Репозиторий: `https://github.com/LeygoodBeneke/mephi-cicd-hw2`

## 2. Registry и теги образа

**Registry:** GitHub Container Registry (GHCR), адрес образа:
`ghcr.io/leygoodbeneke/mephi-cicd-hw2`

**Теги** (владелец приводится к нижнему регистру, как требует GHCR):

| Тег | Когда присваивается |
|-----|---------------------|
| `1.0.0-sha-<7 символов хеша коммита>` (например `1.0.0-sha-8389d5b`) | на каждый `push` — тег для точной трассировки собранного образа до коммита |
| `1.0.0` (версия из `pom.xml`) | при `push` в `main` |
| `latest` | при `push` в `main` |

Версия извлекается из `pom.xml` отдельным шагом, поэтому при повышении версии проекта тег образа обновится автоматически.

## 3. Dockerfile (multistage build)

```dockerfile
# syntax=docker/dockerfile:1

# ========== Stage 1: build ==========
# Сборка Java-приложения: Maven + JDK 17 в одном образе.
FROM maven:3.9-eclipse-temurin-17 AS build

WORKDIR /app

# Сначала только pom.xml — кэшируются зависимости Maven,
# если исходники изменились, а pom нет, слой с зависимостями не пересобирается.
COPY pom.xml .
RUN mvn -B -q dependency:go-offline

# Сборка (включая прогон юнит-тестов)
COPY src ./src
RUN mvn -B clean package

# ========== Stage 2: runtime ==========
# Только JRE (multi-arch amd64/arm64): без исходников, Maven и инструментов сборки.
FROM eclipse-temurin:17-jre

WORKDIR /app

# Непривилегированный пользователь для запуска приложения
RUN groupadd --system app && useradd --system --gid app app

# В runtime попадает только собранный jar
COPY --from=build /app/target/temp-converter.jar app.jar

USER app

# Команда запуска приложения: аргументы передаются при `docker run`
ENTRYPOINT ["java", "-jar", "app.jar"]
```

Пояснение:

- **build-stage** — официальный образ `maven:3.9-eclipse-temurin-17`: здесь выполняется сборка `mvn clean package` (включая юнит-тесты). Слой с зависимостями (`dependency:go-offline`) отделён от копирования исходников для эффективного кэширования.
- **runtime-stage** — официальный образ `eclipse-temurin:17-jre` (multi-arch: amd64/arm64). В финальный образ попадает **только** собранный jar: исходного кода, Maven, JDK и инструментов сборки в нём нет.
- Контейнер запускается от непривилегированного пользователя `app`.
- Команда запуска определена через `ENTRYPOINT`, аргументы конвертации передаются при `docker run`.

## 4. Код pipeline — `.github/workflows/ci-cd.yml`

```yaml
name: CI/CD

on:
  push:
  pull_request:

env:
  REGISTRY: ghcr.io
  # ghcr.io/<owner>/<repo> — вычисляется автоматически из репозитория
  IMAGE_NAME: ${{ github.repository }}

permissions:
  contents: read

jobs:
  build:
    name: Build and test
    runs-on: ubuntu-latest
    timeout-minutes: 15
    steps:
      - name: Checkout sources
        uses: actions/checkout@v7

      - name: Set up JDK 17
        uses: actions/setup-java@v6
        with:
          distribution: temurin
          java-version: '17'
          cache: maven

      - name: Build and run tests
        run: mvn -B verify

      - name: Upload jar artifact
        uses: actions/upload-artifact@v7
        with:
          name: temp-converter-jar
          path: target/temp-converter.jar

  deploy:
    name: Deploy (run artifact)
    needs: build
    runs-on: ubuntu-latest
    timeout-minutes: 10
    steps:
      - name: Set up JDK 17
        uses: actions/setup-java@v6
        with:
          distribution: temurin
          java-version: '17'

      - name: Download jar artifact
        uses: actions/download-artifact@v8
        with:
          name: temp-converter-jar

      - name: Run deployed jar (smoke test)
        run: |
          output=$(java -jar temp-converter.jar 100 C F)
          echo "$output"
          if [ "$output" != "100.00 C = 212.00 F" ]; then
            echo "Unexpected output" >&2
            exit 1
          fi
          echo "Smoke test passed"

  docker:
    name: Docker build, tag and push to GHCR
    needs: build
    runs-on: ubuntu-latest
    timeout-minutes: 20
    permissions:
      contents: read
      packages: write   # право публиковать пакет в GHCR
    if: github.event_name == 'push'
    steps:
      - name: Checkout sources
        uses: actions/checkout@v7

      - name: Set up Docker Buildx
        uses: docker/setup-buildx-action@v3

      - name: Login to GHCR
        uses: docker/login-action@v3
        with:
          registry: ${{ env.REGISTRY }}
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}

      # Тегирование отдельным шагом: версия из pom.xml + короткий sha коммита;
      # для push в main дополнительно версия без суффикса и latest.
      - name: Compute image tags
        id: tags
        env:
          GIT_SHA: ${{ github.sha }}
          GIT_REF: ${{ github.ref }}
        run: |
          # Версия проекта — первая строка <version> в pom.xml (проект не имеет parent)
          VERSION=$(sed -n 's|.*<version>\(.*\)</version>.*|\1|p' pom.xml | head -1)
          SHA_SHORT="${GIT_SHA::7}"
          IMAGE=$(echo "${REGISTRY}/${IMAGE_NAME}" | tr '[:upper:]' '[:lower:]')
          TAGS="${IMAGE}:${VERSION}-sha-${SHA_SHORT}"
          if [ "${GIT_REF}" = "refs/heads/main" ]; then
            TAGS="${TAGS} ${IMAGE}:${VERSION} ${IMAGE}:latest"
          fi
          {
            echo "image=${IMAGE}"
            echo "version=${VERSION}"
            echo "tags=${TAGS}"
          } >> "$GITHUB_OUTPUT"
          echo "Image: ${IMAGE}"
          echo "Tags:  ${TAGS}"

      # Сборка Dockerfile (multistage: сборка jar внутри Docker)
      - name: Build image
        run: |
          args=()
          for tag in ${{ steps.tags.outputs.tags }}; do
            args+=(-t "$tag")
          done
          docker build "${args[@]}" .

      # Проверка собранного образа до публикации
      - name: Smoke test image
        run: |
          image=$(echo '${{ steps.tags.outputs.tags }}' | awk '{print $1}')
          output=$(docker run --rm "$image" 100 C F)
          echo "$output"
          if [ "$output" != "100.00 C = 212.00 F" ]; then
            echo "Unexpected output" >&2
            exit 1
          fi
          echo "Image smoke test passed"

      # Публикация всех собранных тегов в GHCR
      - name: Push image
        run: |
          for tag in ${{ steps.tags.outputs.tags }}; do
            docker push "$tag"
          done
          echo "Published: ${{ steps.tags.outputs.tags }}"
```

## 5. Описание настроенных джоб

Workflow состоит из трёх джоб, выполняемых на `ubuntu-latest`:

| Джоба | Назначение | Зависимости |
|-------|-----------|-------------|
| `build` | Сборка и юнит-тесты jar (`mvn verify`), загрузка артефакта | — |
| `deploy` | Smoke-тест: скачивает артефакт и запускает jar, проверяя вывод `100.00 C = 212.00 F` | после `build` |
| `docker` | **Новый этап в ДЗ №2**: multistage-сборка Docker-образа, тегирование, smoke-тест образа и push в GHCR | после `build` |

**Триггеры** (`on:`): `push` (в любую ветку) и `pull_request`. Джоба `docker` дополнительно ограничена условием `if: github.event_name == 'push'`, чтобы на PR образ не собирался дважды.

**Использованные GitHub Actions:**

- `actions/checkout` — получение исходного кода;
- `actions/setup-java` — установка JDK 17 (Temurin) с кэшем Maven;
- `actions/upload-artifact` / `actions/download-artifact` — передача jar между джобами;
- `docker/setup-buildx-action` — настройка Docker Buildx;
- `docker/login-action` — вход в GHCR от имени `github.actor` через встроенный `secrets.GITHUB_TOKEN` (секреты вручную не создаются; джобе выдано право `packages: write`).

**Выбранный способ тегирования и публикации** — отдельные шаги: сначала шаг `Compute image tags` формирует список тегов (и экспортирует его между шагами через `GITHUB_OUTPUT`), затем `Build image` присваивает все теги одной сборкой (`docker build -t ... -t ...`), шаг `Smoke test image` прогоняет контейнер до публикации, и отдельный шаг `Push image` выполняет `docker push` каждого тега. Такой способ полностью прозрачен: на каждом шаге в логе видно, какие теги созданы и что именно публикуется.

## 6. Успешный запуск pipeline

После push в репозиторий workflow выполнился успешно — джоба `docker` собрала образ, присвоила теги и опубликовала их в GHCR:

*Список workflow-запусков: прогон «Add report draft» (коммит 43aa701, ветка main) завершён успешно за 1м47с*

![Actions — успешные запуски](screenshots/actions-list.png)

*Джоба «Docker build, tag and push to GHCR»: все шаги (Login to GHCR → Compute image tags → Build image → Smoke test image → Push image) выполнены успешно*

![Job docker — build и push](screenshots/job-docker.png)

## 7. Скачивание и запуск опубликованного образа

Образ собран в CI под `linux/amd64` (архитектура GitHub-раннеров), поэтому на Apple Silicon скачивание выполняется с явным указанием платформы:

```bash
# Скачивание образа из GHCR (пакет публичный, логин не требуется)
docker pull --platform linux/amd64 ghcr.io/leygoodbeneke/mephi-cicd-hw2:1.0.0

# Запуск контейнера (аргументы конвертации передаются напрямую)
docker run --rm --platform linux/amd64 ghcr.io/leygoodbeneke/mephi-cicd-hw2:1.0.0 100 C F
# 100.00 C = 212.00 F

docker run --rm --platform linux/amd64 ghcr.io/leygoodbeneke/mephi-cicd-hw2:latest 0 K C
# 0.00 K = -273.15 C
```

*Образ скачан из GHCR:*

![docker pull](screenshots/docker-pull.png)

*Контейнер запущен из опубликованного образа, приложение вернуло результат конвертации:*

![docker run — проверка работы](screenshots/docker-run.png)

## 8. Сложности

1. **Тег `eclipse-temurin:17-jre-alpine` не собирался локально**: у этого тега в манифесте только платформа `linux/amd64`, а локальная машина — Apple Silicon (`linux/arm64`), buildx завершался ошибкой `no match for platform in manifest`. Runtime-образ заменили на multi-arch `eclipse-temurin:17-jre` (amd64+arm64) — он одинаково работает локально и в CI на amd64-раннерах. Размер финального образа при этом остаётся значительно меньше build-образа (в runtime нет Maven и JDK).
2. **Владелец репозитория содержит заглавные буквы**, а GHCR требует нижний регистр в имени образа — в шаге тегирования имя приводится к нижнему регистру (`tr '[:upper:]' '[:lower:]'`), иначе push падает.
3. **Образ публикуется только под `linux/amd64`** (архитектура GitHub-раннеров): при `docker pull` на локальной машине с Apple Silicon (`linux/arm64`) демон отвечает `no matching manifest for linux/arm64/v8`. Решение — скачивать и запускать с явным `--platform linux/amd64` (исполнение под Rosetta-эмуляцией). Альтернатива — настроить в pipeline multi-arch сборку (`docker/setup-qemu-action` + `platforms: linux/amd64,linux/arm64`).
4. **Первый запуск CI упал** с ошибкой `429 Too Many Requests` при скачивании `maven-resources-plugin` из Maven Central (временное ограничение registry). Повторный запуск прошёл успешно без изменений кода.

## 9. Вывод

Java-приложение собирается в Docker-образ многоэтапной сборкой: build-stage собирает jar с помощью Maven, runtime-stage содержит только JRE и сам jar. GitHub Actions pipeline при каждом push автоматически получает исходники, собирает образ, присваивает осмысленные теги (`1.0.0`, `1.0.0-sha-<commit>`, `latest`) и публикует их в GHCR. Опубликованный образ скачивается командой `docker pull` и корректно запускается: приложение в контейнере возвращает результат конвертации температур.
