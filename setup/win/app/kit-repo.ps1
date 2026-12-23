$cargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE ".cargo" }
if (-not [IO.Path]::IsPathFullyQualified($cargoHome)) {
  throw "CARGO_HOME must be an absolute path: $cargoHome"
}

# A link may point at a development build.
$kitRepoBin = Join-Path $cargoHome "bin\kit-repo.exe"
$item = Get-Item -LiteralPath $kitRepoBin -Force -ErrorAction SilentlyContinue
if ($null -ne $item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
  throw "Refusing to replace a link at $kitRepoBin"
}

# An older registry snapshot must not downgrade a Cargo-managed install.
$installed = cargo install --list --color never --root $cargoHome
if ($LASTEXITCODE -ne 0) { throw "Failed to list installed crates (exit code: $LASTEXITCODE)" }
$requirement = "*"
foreach ($line in $installed) {
  if ($line -match '^guanghechen-kit-repo v([^: ]+)') {
    $requirement = ">=$($Matches[1])"
    break
  }
}

cargo install --locked --root $cargoHome --version $requirement guanghechen-kit-repo
