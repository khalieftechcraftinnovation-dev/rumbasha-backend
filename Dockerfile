FROM golang:1.27.4-alpine AS builder

WORKDIR /src

COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/api ./cmd/api \
    && CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/migrate ./cmd/migrate

FROM alpine:3.23

RUN apk add --no-cache ca-certificates tzdata wget \
    && addgroup -S app \
    && adduser -S -G app app \
    && mkdir -p /app/storage /app/logs "/app/docs/Template Upload" \
    && chown -R app:app /app

WORKDIR /app
COPY --from=builder /out/api /app/api
COPY --from=builder /out/migrate /app/migrate
COPY --from=builder ["/src/docs/Template Upload/template_user.xlsx", "/app/docs/Template Upload/template_user.xlsx"]

USER app
EXPOSE 8080
CMD ["/app/api"]
