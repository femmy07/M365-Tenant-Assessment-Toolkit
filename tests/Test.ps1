$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$scriptPath="$root/Assess.ps1"
$temp=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
[void][IO.Directory]::CreateDirectory($temp)
function Check($condition,$label) { if (!$condition) {throw $label}; "PASS $label" }
try {
 $fixture=Get-Content "$root/sample/tenant.json" -Raw | ConvertFrom-Json
 $fixture.users[0].displayName='=Example<script>'
 $fixture | ConvertTo-Json -Depth 12 | Set-Content "$temp/input.json"
 $out=& $scriptPath -OutputRoot $temp -SampleFile "$temp/input.json"
 $d=Split-Path $out.Report
 $u=Import-Csv "$d/Users.csv"
 Check ($u.Count -eq 4 -and $u[0].Review -like 'Priority*') 'role holder'
 Check ($u[1].MFARegistered -eq 'Yes' -and $u[1].Review -eq 'Check licence need') 'member'
 Check ($u[2].Review -eq 'Disabled with licence' -and $u[3].MFARegistered -eq 'Unknown') 'disabled and guest'
 Check ($u[0].Name.StartsWith("'=") -and (Get-Content $out.Report -Raw).Contains('&lt;script&gt;')) 'spreadsheet and HTML encoding'
 Check ((Import-Csv "$d/Licences.csv").Balance -eq 3) 'licence arithmetic'
 Check ((Import-Csv "$d/Roles.csv")[1].Principal -eq 'Unresolved principal') 'unresolved identity'
 # Local stand-ins for every Graph command. No sign-in or network request.
 function Import-Module {}
 $script:connected=$false
 $tenant=[guid]::NewGuid()
 function Get-MgContext {if ($script:connected) { [pscustomobject]@{TenantId=$tenant.ToString()} }}
 function Connect-MgGraph { $script:connected=$true }
 function Disconnect-MgGraph { $script:connected=$false }
 function Invoke-MgGraphRequest {
  param($Method,$Uri,$OutputType)
  if ($Method -ne 'GET') {throw 'Unexpected write'}
  switch -Wildcard ($Uri) {
   '*/users*page=2' { @{value=@($fixture.users[1])}; break }
   '*/users*' { @{value=@($fixture.users[0]);'@odata.nextLink'='https://graph.microsoft.com/v1.0/users?page=2'} }
   '*/userRegistrationDetails' {throw 'Simulated denial'}
   default { @{value=@()} }
  }
 }
 $result=& $scriptPath -TenantId $tenant -OutputRoot $temp -WarningAction SilentlyContinue
 $d=Split-Path $result.Report
 $u=Import-Csv "$d/Users.csv"
 Check ($u.Count -eq 2 -and $result.Status -eq 'PARTIAL' -and $u[0].MFARegistered -eq 'Unknown') 'pagination and missing permission'
 Check (@(Import-Csv "$d/Coverage.csv" | Where-Object Status -eq Unavailable).Count -eq 1) 'empty collections distinct from failed queries'
 Check (!$script:connected) 'disconnect'
} finally {Remove-Item -LiteralPath $temp -Recurse -Force}
