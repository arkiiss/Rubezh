# =========================
# STAGE 1: BUILD
# =========================
FROM sbtscala/scala-sbt:eclipse-temurin-17_1.x AS builder

USER root

WORKDIR /app

# Копируем исходный код
COPY . .

# Собираем сервер и runtime-зависимости
RUN sbt bundle

# =========================
# STAGE 2: RUNTIME
# =========================
FROM debian:bookworm-slim AS runtime

ENV DEBIAN_FRONTEND=noninteractive
ENV BIND_HOST=0.0.0.0
ENV HTTP_PORT=8080
ENV TCP_PORT=5000

# Устанавливаем необходимые компоненты
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       openjdk-17-jre-headless \
       swi-prolog-nox \
       ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Копируем результаты сборки из первого этапа
COPY --from=builder /app/lib/ ./lib/
COPY --from=builder /app/prolog/ ./prolog/

# Создаём непривилегированного пользователя
RUN groupadd --system rubezh \
    && useradd --system --gid rubezh --home-dir /app rubezh \
    && chown -R rubezh:rubezh /app

USER rubezh

EXPOSE 8080 5000

CMD ["java", "-cp", "lib/*", "rubezh.Server"]