FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /nines ./cmd/nines

FROM gcr.io/distroless/static-debian12:nonroot
ARG VERSION=dev
ENV NINES_VERSION=$VERSION
COPY --from=build /nines /nines
EXPOSE 8080 9091
ENTRYPOINT ["/nines"]
