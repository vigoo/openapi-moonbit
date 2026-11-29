// Entrypoint for `openapi-moonbit` executable.

///|
async fn main {
  let raw = @env.args()
  let cli_args : Array[String] = if raw.length() > 1 {
    raw[1:].to_owned()
  } else {
    []
  }
  let (code, stdout_lines, stderr_lines) = @cli.run_cli(cli_args)
  for line in stdout_lines {
    println(line)
  }
  for line in stderr_lines {
    @stdio.stderr.write(@utf8.encode(line + "\n")[:])
  }
  if code != 0 {
    @env.exit(code)
  }
}
