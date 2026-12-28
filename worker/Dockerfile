# Build from the repository root: docker build -f worker/Dockerfile -t mailworker .
FROM swift:6.1 AS build
RUN apt-get update && apt-get install -y --no-install-recommends libsqlite3-dev
WORKDIR /src
COPY Package.swift Package.resolved* ./
RUN swift package resolve
COPY Sources ./Sources
COPY Tests ./Tests
RUN swift build -c release --product mailworker && cp "$(swift build -c release --show-bin-path)/mailworker" /mailworker

FROM swift:6.1-slim
RUN apt-get update && apt-get install -y --no-install-recommends libsqlite3-0 ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=build /mailworker /usr/local/bin/mailworker
RUN useradd --system --uid 10001 worker && mkdir -p /var/lib/mailworker && chown worker /var/lib/mailworker
USER 10001
EXPOSE 8080
ENTRYPOINT ["mailworker"]
