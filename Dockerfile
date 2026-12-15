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
