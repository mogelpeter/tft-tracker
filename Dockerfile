FROM elixir:1.20-slim

RUN apt-get update && \
    apt-get install -y --no-install-recommends ca-certificates openssl git imagemagick && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Dependencies first, so code changes do not fetch them again
COPY mix.exs mix.lock ./
RUN mix local.hex --force && \
    mix local.rebar --force && \
    mix deps.get

COPY . .
RUN MIX_ENV=prod mix compile

# prod: a crashing application ends the VM, so Docker can restart the container
ENV MIX_ENV=prod
CMD ["mix", "run", "--no-halt"]
