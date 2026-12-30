# syntax=docker/dockerfile:1
FROM --platform=$BUILDPLATFORM node:lts-alpine AS web
WORKDIR /web
COPY web/package.json web/package-lock.json ./
RUN npm ci --ignore-scripts --no-fund --no-audit
COPY web/ ./
# Every browser that can run the page reads woff2, so drop the larger woff copies.
RUN npm run build && find dist -name '*.woff' -delete

FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS build
WORKDIR /src
COPY go.mod *.go ./
COPY --from=web /web/dist web/dist
RUN test -z "$(gofmt -l .)" && go vet ./... && go test ./...
ARG TARGETOS TARGETARCH
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -trimpath -ldflags="-s -w" -o /status .

FROM scratch
COPY --from=build /status /status
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/status"]
