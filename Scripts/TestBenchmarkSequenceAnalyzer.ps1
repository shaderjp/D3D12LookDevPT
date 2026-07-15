[CmdletBinding()]
param(
    [string]$PythonExecutable = 'python'
)

$ErrorActionPreference = 'Stop'
$repo = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
& $PythonExecutable (Join-Path $repo 'Tests\AnalyzeBenchmarkSequenceTests.py')
if ($LASTEXITCODE -ne 0) {
    throw "AnalyzeBenchmarkSequenceTests failed with exit code $LASTEXITCODE."
}
