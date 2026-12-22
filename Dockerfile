FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends openjdk-17-jre-headless swi-prolog-nox \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY lib/ ./lib/
COPY prolog/ ./prolog/

EXPOSE 8080
CMD ["java", "-cp", "lib/*", "rubezh.Server"]
