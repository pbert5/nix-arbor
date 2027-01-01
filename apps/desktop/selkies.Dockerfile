FROM node:26-alpine@sha256:5f34ae846dc28d3666d2929d94301a3cf79ca946c36f467525ee869dfb171e33 AS build
WORKDIR /build
COPY Cargo.toml ./
COPY scripts/ci/build-web.sh ./scripts/ci/
COPY web ./web
COPY docs/assets/logo ./docs/assets/logo
RUN sh scripts/ci/build-web.sh
FROM scratch
COPY --from=build /build/dist/web/ /
