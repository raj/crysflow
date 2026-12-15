# HTTP entry point: `crystal build src/main.cr` or `shards build`.
require "./crysflow"

Crysflow::Server.run(Crysflow::Config.from_env)
