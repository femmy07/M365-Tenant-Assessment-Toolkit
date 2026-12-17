# Microsoft 365 Tenant Assessment Toolkit

**Version 1.0.0 · PowerShell 7.2+ · Microsoft Graph v1.0**

A read-only inventory for Microsoft 365 administrators preparing for a handover, licence review or tenant transition. The default run uses four fictional identities. The live run uses delegated interactive authentication and GET requests to Microsoft Graph in the global cloud.

## Start with the offline demo

Extract the whole ZIP. In PowerShell 7, open the extracted directory containing Assess.ps1. Review the script before running it. If Windows blocks the downloaded file, follow your organisation's approved script signing or review process.

```powershell
$PSVersionTable.PSVersion
$result = ./Assess.ps1
Invoke-Item $result.Report
./tests/Test.ps1
```

The demonstration requires no Graph module, tenant, credentials or online service. The expected report shows four accounts, one enabled account without registered MFA, one enabled account with unknown registration and three units of licence balance. The sample directory includes a pre-generated report. Tests run with temporary files and simulated Graph commands.

## Run against an authorised tenant

Use a clean PowerShell 7 session. Install only the authentication module from PowerShell Gallery if missing. Use a protected local folder outside any Git repository or shared sync location for the output.

```powershell
Install-Module Microsoft.Graph.Authentication -Scope CurrentUser -Repository PSGallery
$tenant = [guid](Read-Host 'Enter the authorised Microsoft Entra tenant GUID')
$folder = Join-Path $env:LOCALAPPDATA 'M365Assessment'
$result = ./Assess.ps1 -TenantId $tenant -OutputRoot $folder
$result | Format-List
Invoke-Item $result.Report
```

The folder example is for Windows. On other systems supply a private writable path. Sign in with an authorised work account and confirm the requested tenant and scopes. Obtain administrator consent through your normal approval process. Delegated permissions and your signed-in account's directory roles both matter. The script refuses an existing Graph context and disconnects its process session after collection. It never asks for an application secret.

| Dataset | Delegated permission | Graph reference |
| --- | --- | --- |
| Accounts and assigned SKU IDs | User.Read.All | [Users](https://learn.microsoft.com/graph/api/user-list?view=graph-rest-1.0) |
| Subscription capacity | LicenseAssignment.Read.All | [Subscribed SKUs](https://learn.microsoft.com/graph/api/subscribedsku-list?view=graph-rest-1.0) |
| MFA registration | AuditLog.Read.All | [Registration details and supported roles](https://learn.microsoft.com/graph/api/authenticationmethodsroot-list-userregistrationdetails?view=graph-rest-1.0) |
| Direct directory roles | RoleManagement.Read.Directory | [Assignments](https://learn.microsoft.com/graph/api/rbacapplication-list-roleassignments?view=graph-rest-1.0) and [definitions](https://learn.microsoft.com/graph/api/rbacapplication-list-roledefinitions?view=graph-rest-1.0) |

## Interpret the exports

Each run creates a unique directory. Open Assessment.html locally. It embeds the report tables and uses no remote assets. The CSV files use UTF-8 with BOM.

- Coverage.csv records which queries succeeded. If Users fails, the assessment stops. Other failures produce PARTIAL and an unavailable dataset. Check consent, role access, report availability, licensing and connectivity before trying again. A header-only CSV can indicate an unavailable dataset. Check coverage first.
- Users.csv lists members, guests, enabled state, product assignments, MFA registration, direct roles and review prompts. Unknown registration is distinct from No. Registration cannot prove enforcement or sign-in behaviour. Review guests with their home organisation where appropriate.
- Licences.csv calculates enabled units minus consumed units. Negative values remain visible. A disabled account may still need a licence. Confirm retention, mailbox and operational requirements before making changes.
- Roles.csv includes direct assignments and their scopes. A role holder may have limited scope. Unresolved principal IDs may represent groups, applications or accounts outside the user inventory. Group expansion, eligible PIM roles and effective access analysis are outside this version.

## Protect report data

Live reports contain personal and administrative information. Restrict access, apply your retention policy and keep live exports out of source control. Share only synthetic examples publicly. Do not overwrite sample/tenant.json with tenant data. Treat the report as a review aid. It makes no configuration changes and supplies no compliance certification.

## Test and publish

The tests cover sample findings, HTML escaping, CSV formula handling, pagination, partial data, licence arithmetic, unresolved identities and disconnect behaviour. Live tenant behaviour still requires a controlled pilot. For a pilot, compare a known role holder, a guest, a disabled account and one subscription against the admin portals.

To publish, create an empty repository named M365-Tenant-Assessment-Toolkit. Upload README.md, Assess.ps1, .gitignore, sample and tests from this folder. Preserve subdirectories. Do not upload reports or any real data. Suggested description — Read-only Microsoft 365 user, licensing, MFA registration and directory role reports with an offline demonstration.
