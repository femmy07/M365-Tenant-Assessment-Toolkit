#requires -Version 7.2
[CmdletBinding(DefaultParameterSetName='Demo')]
param(
 [Parameter(ParameterSetName='Demo')][string]$SampleFile = "$PSScriptRoot/sample/tenant.json",
 [Parameter(Mandatory,ParameterSetName='Live')][guid]$TenantId,
 [string]$OutputRoot = "$PSScriptRoot/reports"
)
$ErrorActionPreference = 'Stop'
$live = $PSCmdlet.ParameterSetName -eq 'Live'
$mode = if ($live) { "LIVE / $TenantId" } else { 'OFFLINE / sample or supplied snapshot' }
$routes = [ordered]@{
 users='users?$select=id,displayName,userPrincipalName,accountEnabled,userType,assignedLicenses'
 skus='subscribedSkus?$select=skuId,skuPartNumber,consumedUnits,prepaidUnits,capabilityStatus'
 mfa='reports/authenticationMethods/userRegistrationDetails'
 definitions='roleManagement/directory/roleDefinitions?$select=id,displayName'
 roles='roleManagement/directory/roleAssignments?$select=principalId,roleDefinitionId,directoryScopeId,appScopeId'
}
function Read-Pages([string]$route) {
 $uri = "https://graph.microsoft.com/v1.0/$route"
 $seen = [Collections.Generic.HashSet[string]]::new()
 while ($uri) {
  if ($uri -cnotmatch '^https://graph\.microsoft\.com/v1\.0/' -or !$seen.Add($uri)) { throw 'Invalid paging link' }
  $page = Invoke-MgGraphRequest -Method GET -Uri $uri -OutputType PSObject -ErrorAction Stop
  if ($null -eq $page.value) { throw 'Missing collection' }
  $page.value
  $uri = $page.'@odata.nextLink'
 }
}
$data=@{}
$failed=@()
if ($live) {
 Import-Module Microsoft.Graph.Authentication -ErrorAction Stop
 if (Get-MgContext) { throw 'Use a fresh PowerShell process without an existing Graph context.' }
 $scopes='User.Read.All','LicenseAssignment.Read.All','AuditLog.Read.All','RoleManagement.Read.Directory'
 try {
  Connect-MgGraph -TenantId $TenantId.ToString() -Scopes $scopes -ContextScope Process -NoWelcome -ErrorAction Stop
  if ((Get-MgContext).TenantId -ne $TenantId.ToString()) { throw 'Unexpected tenant' }
  foreach ($key in $routes.Keys) {
   try { $data[$key]=@(Read-Pages $routes[$key]) }
   catch {
    if ($key -eq 'users') { throw }
    $failed+=$key
    $data[$key]=@()
    Write-Warning "Unavailable dataset ($key). Check access, licensing and connectivity."
   }
  }
 } finally { if (Get-MgContext) { Disconnect-MgGraph | Out-Null } }
} else {
 $snapshot=Get-Content -Raw -LiteralPath $SampleFile | ConvertFrom-Json
 foreach ($key in $routes.Keys) {
  if ($snapshot.$key -isnot [array]) { throw "Expected an array for $key" }
  $data[$key]=$snapshot.$key
 }
}
$names=@{}; $reg=@{}; $products=@{}; $defs=@{}; $direct=@{}
foreach ($r in $data.mfa) { $reg[$r.id]=$r.isMfaRegistered }
foreach ($r in $data.definitions) { $defs[$r.id]=$r.displayName }
foreach ($r in $data.roles) { $direct[$r.principalId]=$true }
$licenses=@(foreach ($r in $data.skus) {
 $products[$r.skuId]=$r.skuPartNumber
 $free=if ($null -ne $r.prepaidUnits.enabled -and $null -ne $r.consumedUnits) { [long]$r.prepaidUnits.enabled - [long]$r.consumedUnits } else { 'Unknown' }
 [pscustomobject]@{SKU=$r.skuPartNumber;Status=$r.capabilityStatus;Enabled=$r.prepaidUnits.enabled;Consumed=$r.consumedUnits;Balance=$free}
})
$users=@(foreach ($u in $data.users) {
 if (!$u.id -or $names.ContainsKey($u.id)) { throw 'Missing or duplicate user ID' }
 $names[$u.id]=$u.userPrincipalName
 $m=if ($reg[$u.id] -isnot [bool]) {'Unknown'} elseif ($reg[$u.id]) {'Yes'} else {'No'}
 $assigned=@(foreach ($p in $u.assignedLicenses) { if ($products[$p.skuId]) {$products[$p.skuId]} else {$p.skuId} })
 $sku=if ($null -eq $u.assignedLicenses) {'Unknown'} elseif (!$assigned.Count) {'None'} else {$assigned -join ', '}
 $role=if ($failed -contains 'roles') {'Unknown'} elseif ($direct[$u.id]) {'Yes'} else {'No'}
 $review=@()
 if ($u.accountEnabled -eq $true) {
  if ($m -eq 'No') { if ($role -eq 'Yes') {$review+='Priority - role holder without registered MFA'} else {$review+='MFA not registered'} }
  if ($m -eq 'Unknown') {$review+='Verify MFA status'}
  if ($sku -eq 'None' -and $u.userType -eq 'Member') {$review+='Check licence need'}
 } elseif ($u.accountEnabled -eq $false -and $assigned.Count) {$review+='Disabled with licence'}
 if ($null -eq $u.accountEnabled) {$review+='Verify account status'}
 [pscustomobject]@{Name=$u.displayName;UPN=$u.userPrincipalName;Type=$u.userType;Enabled=$u.accountEnabled;MFARegistered=$m;DirectRole=$role;Licences=$sku;Review=$review -join ' / '}
})
$roles=@(foreach ($r in $data.roles) {
 $who=if ($names[$r.principalId]) {$names[$r.principalId]} else {'Unresolved principal'}
 $title=if ($defs[$r.roleDefinitionId]) {$defs[$r.roleDefinitionId]} else {$r.roleDefinitionId}
 [pscustomobject]@{Role=$title;Principal=$who;PrincipalId=$r.principalId;DirectoryScope=$r.directoryScopeId;AppScope=$r.appScopeId}
})
$coverage=@(foreach ($k in $routes.Keys) {
 $state=if ($failed -contains $k) {'Unavailable'} else {'Loaded'}
 $count=if ($state -eq 'Loaded') {$data[$k].Count} else {'Unknown'}
 [pscustomobject]@{Dataset=$k;Status=$state;Rows=$count}
})
$stamp=[datetime]::UtcNow
$dir=Join-Path $OutputRoot ($stamp.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8))
[void][IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($dir))
function SafeCell($x) {
 if ($x -is [string] -and $x -match '^[\s\p{C}]*[=+@-]') {return "'$x"}
 return $x
}
function Encode-Cell($x) { [Net.WebUtility]::HtmlEncode([string]$x) }
function Section($title,$rows,$cols,$source) {
 $path=Join-Path $dir "$title.csv"
 if ($rows.Count) {
  $rows | ForEach-Object {
   $line=[ordered]@{}
   foreach ($c in $cols) {$line[$c]=SafeCell $_.$c}
   [pscustomobject]$line
  } | Export-Csv -LiteralPath $path -NoTypeInformation -Encoding utf8BOM
 } else { ($cols -join ',') | Set-Content -LiteralPath $path -Encoding utf8BOM }
 "<h2>$title</h2>"
 if ($failed -contains $source) { '<p>Unavailable. See coverage.</p>'; return }
 if (!$rows.Count) {'<p>No records returned.</p>';return}
 '<div><table><thead><tr>'
 foreach ($c in $cols) {"<th>$c</th>"}
 '</tr></thead><tbody>'
 foreach ($row in $rows) {
  '<tr>'
  foreach ($c in $cols) {"<td>$(Encode-Cell $row.$c)</td>"}
  '</tr>'
 }
 '</tbody></table></div>'
}
$missing=@($users | Where-Object { $_.Enabled -eq $true -and $_.MFARegistered -eq 'No' }).Count
$unknown=@($users | Where-Object { $_.Enabled -eq $true -and $_.MFARegistered -eq 'Unknown' }).Count
$status=if ($failed.Count) {'PARTIAL'} else {'All datasets loaded'}
& {
@"
<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Microsoft 365 tenant assessment</title>
<style>body{font:16px/1.5 system-ui;color:#16334d;background:#eff5f7;margin:4%}header{background:#10334b;color:white;padding:2rem;border-top:6px solid #2fc4b3}h1{line-height:1.15}h2{margin-top:2em}div{overflow:auto}table{border-collapse:collapse;width:100%;background:white;font-size:14px}td,th{text-align:left;padding:12px;border-bottom:1px solid #d9e3eb}th{background:#155965;color:white}tr:nth-child(even){background:#f7fafb}strong{color:#00665d} @media print{body{margin:0}table{font-size:9px}td,th{padding:3px;overflow-wrap:anywhere}div{overflow:visible}}</style>
<header>$mode<h1>Microsoft 365 tenant assessment</h1>$($stamp.ToString('u')) &middot; $status</header>
<p><strong>$($users.Count) users</strong> &nbsp; Enabled accounts with MFA unregistered: $missing &nbsp; Unknown MFA status among enabled accounts: $unknown</p>
<p>Registration does not establish enforcement. Unknown means no usable registration result. Review flags require context before action.</p>
"@
 Section Coverage $coverage @('Dataset','Status','Rows') ''
 Section Users $users @('Name','UPN','Type','Enabled','MFARegistered','DirectRole','Licences','Review') 'users'
 '<p>Balance is enabled units minus consumed units. Confirm subscription terms before reallocating licences.</p>'
 Section Licences $licenses @('SKU','Status','Enabled','Consumed','Balance') 'skus'
 '<p>Direct directory assignments only. Group members and eligible PIM assignments are outside scope. Unresolved principals may include groups or applications.</p>'
 Section Roles $roles @('Role','Principal','PrincipalId','DirectoryScope','AppScope') 'roles'
 '</html>'
} | Set-Content -LiteralPath (Join-Path $dir 'Assessment.html') -Encoding utf8
[pscustomobject]@{Status=$status;Report=(Resolve-Path -LiteralPath (Join-Path $dir 'Assessment.html')).Path}
