# Builds the kokow command from source and installs it for the current user.
#   KOKOW_HOME     install directory (default: ~\.kokow)
#   KOKOW_SOURCE   use this checkout instead of cloning
#   KOKOW_NO_PATH  set to 1 to leave PATH unchanged
& {
  $ErrorActionPreference = 'Stop'
  if (-not (Get-Command zig -ErrorAction SilentlyContinue)) {
    throw 'Zig 0.17.1 is required: https://ziglang.org/download/'
  }
  $version = (zig version)
  if ($version -ne '0.17.1') { Write-Warning "KokoW is built and tested with Zig 0.17.1, found $version" }

  $dest = if ($env:KOKOW_HOME) { $env:KOKOW_HOME } else { Join-Path $HOME '.kokow' }
  $source = $env:KOKOW_SOURCE
  $temporary = $null
  if (-not $source) {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'Git is required.' }
    $temporary = Join-Path ([IO.Path]::GetTempPath()) ('kokow-' + [guid]::NewGuid())
    git clone --quiet --depth 1 https://github.com/ivanUri/kokoW $temporary
    if ($LASTEXITCODE -ne 0) { throw 'git clone failed.' }
    $source = $temporary
  }
  try {
    Push-Location $source
    try {
      zig build cli -Doptimize=ReleaseSafe --prefix $dest
      if ($LASTEXITCODE -ne 0) { throw 'zig build failed.' }
    } finally { Pop-Location }
  } finally {
    if ($temporary) { Remove-Item -Recurse -Force $temporary -ErrorAction SilentlyContinue }
  }

  $bin = Join-Path $dest 'bin'
  Write-Host "Installed kokow to $bin"
  if ($env:KOKOW_NO_PATH -eq '1') { return }
  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  if (($userPath -split ';') -notcontains $bin) {
    [Environment]::SetEnvironmentVariable('Path', "$($userPath.TrimEnd(';'));$bin", 'User')
    Write-Host 'Added it to your user PATH. Open a new terminal to use it.'
  }
  if (($env:Path -split ';') -notcontains $bin) { $env:Path += ";$bin" }
}
