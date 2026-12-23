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

cargo install --locked --root $cargoHome guanghechen-kit-repo
