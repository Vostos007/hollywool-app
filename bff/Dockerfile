# Hollywool BFF image. Build context: repository root (needs bff/ only).
FROM golang:1.27.5-alpine AS build
WORKDIR /src
ENV CGO_ENABLED=0 GOFLAGS=-trimpath GOTOOLCHAIN=local
COPY bff/go.mod bff/go.sum ./
RUN go mod download
COPY bff/ ./
RUN go build -ldflags="-s -w" -o /out/bff ./cmd/bff

# Static binary on distroless: no shell, no package manager, runs as uid 65532.
FROM gcr.io/distroless/static-debian13:nonroot
COPY --from=build /out/bff /bff
ENV HW_ADDR=0.0.0.0:8080
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s CMD ["/bff", "healthcheck"]
ENTRYPOINT ["/bff"]
CMD ["serve"]
