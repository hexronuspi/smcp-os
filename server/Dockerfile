FROM golang:1.26-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -o /smcp ./cmd/smcp

FROM gcr.io/distroless/static-debian12
COPY --from=build /smcp /smcp
COPY --from=build /src/db /db
EXPOSE 8080
ENTRYPOINT ["/smcp"]
