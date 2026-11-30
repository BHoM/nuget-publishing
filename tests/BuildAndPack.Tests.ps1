<#
Static checks of Invoke-BuildAndPack.ps1, which deletes C:\ProgramData\BHoM and so runs only on a hosted
runner. The script is parsed, never run. Also checks the verify step of publish-nuget.yml, whose
Invoke-Verify call is otherwise exercised only by a real run.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$scriptPath = Join-Path $root 'scripts/Invoke-BuildAndPack.ps1'

$failures = 0
function Check([string]$Name, [scriptblock]$Test) {
    try { $detail = & $Test; Write-Host "PASS  $Name$(if ($detail) { " -> $detail" })" }
    catch { $script:failures++; Write-Host "FAIL  ${Name}: $($_.Exception.Message)" }
}
function Read-Script([string]$Path) {
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    if ($errors.Count -gt 0) { throw "$Path does not parse: $($errors[0].Message)" }
    [pscustomobject]@{ Ast = $ast; Tokens = $tokens }
}
function Find-Command($Ast, [string]$Name) {
    @($Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq $Name }, $true))
}
function Test-InsideIf($Node) {
    for ($p = $Node.Parent; $p; $p = $p.Parent) { if ($p -is [System.Management.Automation.Language.IfStatementAst]) { return $true } }
    return $false
}

$build = Read-Script $scriptPath

Check 'has comment-based help with a synopsis and a description' {
    $help = $build.Ast.GetHelpContent()
    if (-not $help -or -not $help.Synopsis -or -not $help.Description) { throw 'synopsis or description missing' }
    $help.Synopsis.Trim()
}
Check 'is an advanced script' {
    $attrs = @($build.Ast.ParamBlock.Attributes | ForEach-Object { $_.TypeName.Name })
    if ($attrs -notcontains 'CmdletBinding') { throw "param block attributes: $($attrs -join ', ')" }
    'CmdletBinding'
}
Check 'nuget restore and the Debug build run once each, before the config branch' {
    $calls = Find-Command $build.Ast 'Invoke-Logged'
    $restore = @($calls | Where-Object { $_.Extent.Text -match '-Arguments "restore ' })
    $debug = @($calls | Where-Object { $_.Extent.Text -match 'Configuration=Debug' })
    if ($restore.Count -ne 1 -or $debug.Count -ne 1) { throw "restore $($restore.Count), Debug $($debug.Count)" }
    if ((Test-InsideIf $restore[0]) -or (Test-InsideIf $debug[0])) { throw 'still inside an if' }
    if ($restore[0].Extent.StartOffset -gt $debug[0].Extent.StartOffset) { throw 'Debug build before restore' }
    "$($calls.Count) Invoke-Logged calls"
}
Check 'every Add-Content and Set-Content names its encoding' {
    $writes = @(Find-Command $build.Ast 'Add-Content') + @(Find-Command $build.Ast 'Set-Content')
    $bare = @($writes | Where-Object { $_.Extent.Text -notmatch '-Encoding\s+utf8' })
    if ($bare.Count -gt 0) { throw "no -Encoding: $($bare[0].Extent.Text)" }
    "$($writes.Count) writes"
}
Check 'no line is longer than 115 characters' {
    $long = @(Get-Content -LiteralPath $scriptPath | Where-Object { $_.Length -gt 115 })
    if ($long.Count -gt 0) { throw "$($long.Count) long, first: $($long[0])" }
    'none'
}
Check 'no backtick escapes a colon after a variable' {
    $hits = @(Select-String -LiteralPath $scriptPath -SimpleMatch '`:')
    if ($hits.Count -gt 0) { throw "line $($hits[0].LineNumber)" }
    'none'
}
foreach ($file in @('scripts/Invoke-BuildAndPack.ps1', 'scripts/BotReplica.psm1')) {
    Check "$file has no backtick line continuation" {
        $parsed = Read-Script (Join-Path $root $file)
        $cont = @($parsed.Tokens | Where-Object { $_.Kind -eq 'LineContinuation' })
        if ($cont.Count -gt 0) { throw "line $($cont[0].Extent.StartLineNumber)" }
        'none'
    }
}

# The verify step's run block, cut from the workflow by its indentation.
Check 'verify step: no backtick continuation, and its splat binds to Invoke-Verify' {
    $lines = Get-Content -LiteralPath (Join-Path $root '.github/workflows/publish-nuget.yml')
    $at = [Array]::IndexOf($lines, '      - name: Check nuget.org')
    if ($at -lt 0) { throw 'step "Check nuget.org" not found' }
    $run = [Array]::FindIndex($lines, $at, [Predicate[string]] { param($l) $l -ceq '        run: |' })
    $body = [System.Collections.Generic.List[string]]::new()
    for ($i = $run + 1; $i -lt $lines.Count -and ($lines[$i] -like '          *' -or $lines[$i] -eq ''); $i++) { $body.Add($lines[$i]) }
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput(($body -join "`n"), [ref]$tokens, [ref]$errors)
    if ($errors.Count -gt 0) { throw "does not parse: $($errors[0].Message)" }
    if (@($tokens | Where-Object { $_.Kind -eq 'LineContinuation' }).Count -gt 0) { throw 'backtick continuation' }
    $call = @(Find-Command $ast 'Invoke-Verify')
    if ($call.Count -ne 1 -or $call[0].Extent.Text -cne 'Invoke-Verify @verify') { throw "call: $($call | ForEach-Object { $_.Extent.Text })" }
    $table = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$verify' }, $true)
    $keys = @($table.Right.Expression.KeyValuePairs | ForEach-Object { $_.Item1.Value })
    Import-Module (Join-Path $root 'scripts/Validate.psm1') -Force
    $params = (Get-Command Invoke-Verify).Parameters.Values
    $unknown = @($keys | Where-Object { $_ -notin $params.Name })
    $mandatory = @($params | Where-Object { $_.Attributes | Where-Object { $_ -is [Parameter] -and $_.Mandatory } } | ForEach-Object { $_.Name })
    $missing = @($mandatory | Where-Object { $_ -notin $keys })
    if ($unknown.Count -gt 0 -or $missing.Count -gt 0) { throw "unknown: $($unknown -join ', '); missing: $($missing -join ', ')" }
    # [bool]'false' is $true, so the rehearsal flag must stay a comparison with the exact string.
    $rehearsal = @($table.Right.Expression.KeyValuePairs | Where-Object { $_.Item1.Value -eq 'Rehearsal' })[0].Item2.Extent.Text
    if ($rehearsal -cne "`$env:REHEARSAL -eq 'true'") { throw "Rehearsal = $rehearsal" }
    "keys $($keys -join ', ')"
}

Write-Host "PowerShell $($PSVersionTable.PSVersion): $failures failed."
if ($failures -gt 0) { exit 1 }
