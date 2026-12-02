param([string]$DevEcoHome = 'D:\DevEco Studio')

# OHAZUKU P0 probe build.
# Produces: entry\build\default\outputs\default\entry-default-unsigned.hap
$ErrorActionPreference = 'Stop'

$env:DEVECO_SDK_HOME = Join-Path $DevEcoHome 'sdk'
$env:JAVA_HOME       = Join-Path $DevEcoHome 'jbr'
$env:NODE_HOME       = Join-Path $DevEcoHome 'tools/node'
$env:Path = "$env:NODE_HOME;$env:JAVA_HOME\bin;$env:Path"

Push-Location $PSScriptRoot
try {
  & (Join-Path $DevEcoHome 'tools/hvigor/bin/hvigorw.bat') assembleHap `
      --mode module -p product=default -p buildMode=debug --no-daemon
  if ($LASTEXITCODE -ne 0) { throw "HAP build failed with exit code $LASTEXITCODE" }
} finally {
  Pop-Location
}
