# Tests run with --no-start: no Discord login, no Riot requests.
# Redis tests are tagged :redis and need a disposable Redis (REDIS_HOST/REDIS_PORT).
for app <- [:req, :redix, :hammer], do: {:ok, _} = Application.ensure_all_started(app)

ExUnit.start(exclude: if(System.get_env("REDIS_HOST"), do: [], else: [:redis]))
