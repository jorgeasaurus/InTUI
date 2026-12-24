# InTUI - Intune Terminal User Interface

A PowerShell terminal UI for managing Microsoft Intune resources via Microsoft Graph API. Uses a custom ANSI TUI engine with Catppuccin Mocha colors, Unicode box-drawing, gradient decorations, and flicker-free cursor-positioned redraws. Mimics the Intune admin center experience directly in your terminal.

[![CI/CD](https://github.com/jorgeasaurus/InTUI/actions/workflows/ci.yml/badge.svg)](https://github.com/jorgeasaurus/InTUI/actions/workflows/ci.yml)
[![PSGallery Version](https://img.shields.io/powershellgallery/v/InTUI?label=PSGallery)](https://www.powershellgallery.com/packages/InTUI)
[![PSGallery Downloads](https://img.shields.io/powershellgallery/dt/InTUI?label=Downloads)](https://www.powershellgallery.com/packages/InTUI)
![PowerShell](https://img.shields.io/badge/PowerShell-7.2+-blue)
![Graph API](https://img.shields.io/badge/Microsoft%20Graph-v1.0%20%7C%20beta-green)
[![License](https://img.shields.io/github/license/jorgeasaurus/InTUI)](LICENSE)
![Platform](https://img.shields.io/badge/Platform-Windows%20%7C%20macOS%20%7C%20Linux-lightgrey)

<p align="center">
  <img src="Media/Intui.png" alt="InTUI Screenshot" width="700">
</p>

## Features

- **Devices** - Browse all managed devices, filter by OS (Windows, iOS, macOS, Android), view compliance overview, device details with hardware info, Defender threat status panel, execute remote actions (sync, restart, rename, retire, wipe), and bulk operations
- **Apps** - Browse all managed apps, filter by platform or type (Win32, Store, Web, M365), view assignments, monitor device/user install status, view Win32 app dependencies and supersedence, create app assignments, and bulk assign to groups
- **App Protection** - Browse iOS, Android, and Windows MAM policies, view VPP token status and license tracking
- **Users** - Browse and search users, view managed devices, app installations, group memberships, and license details
- **Groups** - Browse security, M365, and dynamic groups, view members, owners, device members, and dynamic membership rules
- **Configuration Profiles** - Browse device configuration profiles, filter by platform, view assignments, device status summaries, and conflict detection
- **Compliance Policies** - Browse compliance policies by platform, view assignments, per-setting status, and device compliance states
- **Scripts & Remediations** - Browse PowerShell scripts and proactive remediations, view assignments, device run states, and script content
- **Enrollment** - View Autopilot devices and deployment profiles, enrollment configurations (ESP), Apple Push Certificate status, and Apple DEP/ABM token management
- **Security** - Browse security baselines, endpoint protection policies, lookup BitLocker recovery keys, view Defender overview, and activate/deactivate eligible Entra ID PIM roles
- **Conditional Access** - Browse CA policies (read-only), view named locations, and filter sign-in logs
- **Reports** - Stale device reports, app install failure summaries, license utilization, compliance trend charts, and enrollment trend charts
- **What's Applied** - Unified view of all policies, profiles, and apps targeting a specific device or user
- **Multi-Tenant** - Save tenant profiles for quick switching, and view a tenant health summary
- **Dashboard** - Summary panels with device, app, user, and group counts plus compliance statistics, with live auto-refresh mode
- **Connection Wizard** - Interactive TUI-driven connection flow with cloud environment selection, auth method choice (browser, device code, service principal), and saved tenant profiles

### Entra ID PIM

Activate and deactivate eligible directory roles from the Security menu. InTUI warns on already-active roles, prevents too-soon deactivation attempts, and refreshes the delegated browser token after role changes.

<p align="center">
  <img src="Media/PIMActFlow.png" alt="InTUI Entra ID PIM activation flow" width="560">
</p>

### Tools

- **Global Search** - Search across devices, apps, users, and groups simultaneously
- **Navigation History** - Recently visited views for quick re-navigation
- **Caching** - Local response caching with configurable TTL for faster navigation. The cache is separate per tenant and account, is cleared by any change made in InTUI, and never holds BitLocker recovery keys
- **Assignment Conflicts** - Detect groups targeted by multiple policies with conflicting settings
- **Logging** - Each session writes a log to `.intui_logs` in your user profile. Logs can contain user names, request URLs, and search terms
- **Error Code Lookup** - Maps common Intune error codes to descriptions and remediation steps

### Navigation

- Arrow-key interactive menus with accordion sections (falls back to numbered input on non-interactive terminals)
- Breadcrumb trails show your current location
- Drill-through navigation between entities (e.g., User -> Devices -> Device Detail)
- Back navigation at every level (Escape key)
- Catppuccin Mocha color palette with gradient-decorated borders

## Prerequisites

- PowerShell 7.2+
- [Microsoft.Graph.Authentication](https://www.powershellgallery.com/packages/Microsoft.Graph.Authentication) module

## Installation

```powershell
# From PSGallery
Install-Module -Name InTUI -Scope CurrentUser
```

Or install from source:

```powershell
git clone https://github.com/jorgeasaurus/InTUI.git
cd InTUI
./Start-InTUI.ps1 -Install
```

## Usage

```powershell
# Launch (opens interactive connection wizard)
./Start-InTUI.ps1

# Connect to a specific tenant
./Start-InTUI.ps1 -TenantId "contoso.onmicrosoft.com"

# Service principal auth
./Start-InTUI.ps1 -TenantId $tid -ClientId $cid -ClientSecret $sec

# GCC High environment
./Start-InTUI.ps1 -TenantId $tid -Environment USGov

# Or import as a module
Import-Module ./InTUI.psd1
intui

# Device code flow (headless/remote terminals)
Connect-InTUI -UseDeviceCode

# WAM-free browser auth (default delegated auth path)
Connect-InTUI -UseBrowserAuth

# Interactive connection wizard
Connect-InTUI -Interactive
```

## Authentication Notes

InTUI supports both delegated user sessions and app-only service principal sessions.

- **Delegated user session** - WAM-free system browser auth by default, or device-code auth for headless/remote terminals.
- **Service principal session** - App registration with `TenantId`, `ClientId`, and `ClientSecret`.
- **Clouds** - Global/GCC, GCC High, DoD, and China endpoints are supported through the `-Environment` parameter.

For browser auth, InTUI uses its own PKCE loopback flow and then hands the acquired access token to `Connect-MgGraph -AccessToken`. This avoids WAM-dependent interactive auth while preserving Microsoft Graph SDK request handling.

<p align="center">
  <img src="Media/Auth.png" alt="InTUI branded browser authentication completion page" width="420">
</p>

### Known Intune Authorization Issue

We have seen tenants where delegated user sessions can successfully sign in to Microsoft Graph, but Intune-backed `deviceManagement/*` requests still fail with `401 Unauthorized` or nested Intune `Forbidden` errors. In the same tenant:

- the Intune portal can still work
- a custom app registration using service principal auth can still work
- the failure is isolated to the delegated Graph client session

This has been most visible after moving an admin account from permanent directory roles to PIM-eligible roles. A successful PIM elevation and Graph sign-in do not always mean the downstream Intune delegated authorization path has refreshed yet.

### What To Try

1. Use InTUI's PIM activation/deactivation views so the app can refresh the delegated browser token after the role change.
2. Wait a few minutes after PIM activation and reconnect again if Intune-backed calls still return stale authorization errors.
3. Recheck enterprise app consent for the delegated Graph client if the problem persists.
4. Use a service principal / app registration for automation or as a workaround when delegated Intune calls remain blocked.

### Practical Guidance

- Prefer delegated auth when you want an interactive, user-scoped session.
- Prefer a service principal when you need reliable unattended access or when delegated Intune authorization is inconsistent in your tenant.
- If delegated auth fails but service principal auth succeeds, the issue is usually in the delegated app/session authorization path rather than the Graph endpoint itself.

## Project Structure

```text
InTUI/
├── Start-InTUI.ps1           # Launch script with dependency installer
├── InTUI.psd1                # Module manifest
├── InTUI.psm1                # Root module
├── Private/
│   ├── AnsiPalette.ps1       # Catppuccin Mocha colors, markup parser, Write-InTUIText
│   ├── AnsiGradient.ps1      # Per-character RGB gradient interpolation
│   ├── AnsiWidth.ps1         # Console width detection
│   ├── AnsiCapability.ps1    # Arrow key and true color detection
│   ├── BrowserAuth.ps1       # WAM-free browser auth using OAuth PKCE
│   ├── BrowserAuthPages.ps1  # Branded browser auth completion pages
│   ├── RenderAccordionBox.ps1# Accordion section box renderer
│   ├── RenderMenuBox.ps1     # Unicode-bordered menu box renderer
│   ├── RenderPanel.ps1       # Content panel with gradient borders
│   ├── RenderTable.ps1       # Auto-width column table renderer
│   ├── RenderBarChart.ps1    # Horizontal bar chart with block chars
│   ├── MenuArrowSingle.ps1   # Arrow-key single selection
│   ├── MenuArrowMulti.ps1    # Arrow-key multi-select (Space/A/Enter)
│   ├── MenuArrowAccordion.ps1# Accordion-style expandable menu
│   ├── MenuClassic.ps1       # Numbered input fallback
│   ├── InputPrompt.ps1       # Text input and Y/N confirmation
│   ├── SpinnerProgress.ps1   # Rotating spinner with elapsed time
│   ├── UIHelpers.ps1         # High-level UI abstraction layer
│   ├── GraphHelpers.ps1      # Graph API connection, pagination, requests
│   ├── ConnectionWizard.ps1  # Interactive connection flow with env/auth selection
│   ├── Logging.ps1           # Logging system
│   ├── PimRoleActivation.ps1 # Entra ID PIM role helpers
│   ├── Configuration.ps1     # Configuration management
│   ├── TenantProfiles.ps1    # Multi-tenant profile switching
│   ├── BulkOperations.ps1    # Bulk device actions and CSV export
│   ├── Cache.ps1             # Local response caching with TTL
│   ├── KeyboardShortcuts.ps1 # Help display
│   ├── GlobalSearch.ps1      # Cross-entity search
│   ├── NavigationHistory.ps1 # Recently visited view tracking
│   ├── AssignmentConflicts.ps1# Multi-policy conflict detection
│   └── ErrorCodeLookup.ps1   # Intune error code descriptions and remediation
├── Public/
│   ├── Connect-InTUI.ps1     # Connect-InTUI function
│   ├── Start-InTUI.ps1       # Start-InTUI entry point
│   └── Export-InTUIData.ps1  # Non-interactive data export for scripting
└── Views/
    ├── Dashboard.ps1              # Summary dashboard with auto-refresh
    ├── Devices.ps1                # Device management views
    ├── Apps.ps1                   # App management and assignments
    ├── AppProtection.ps1          # MAM policies and VPP tokens
    ├── Users.ps1                  # User management views
    ├── Groups.ps1                 # Group management views
    ├── ConfigurationProfiles.ps1  # Config profiles with conflict detection
    ├── CompliancePolicies.ps1     # Compliance policy views
    ├── Scripts.ps1                # PowerShell scripts and remediations
    ├── Enrollment.ps1             # Autopilot, ESP, and DEP/ABM tokens
    ├── Security.ps1               # Security baselines and Defender
    ├── PimRoleActivation.ps1      # Entra ID PIM activation/deactivation
    ├── ConditionalAccess.ps1      # CA policies, locations, sign-in logs
    ├── Reports.ps1                # Reports and trend charts
    └── WhatsApplied.ps1           # Unified policy/app view per device or user
```

## Graph API Design

InTUI uses:

- **`Microsoft.Graph.Authentication`** for connection and token management
- **`Invoke-MgGraphRequest`** for all API calls
- **OAuth 2.0 PKCE** for InTUI's WAM-free delegated browser sign-in flow

No other Microsoft.Graph sub-modules are required. This keeps the dependency footprint minimal and gives full control over API calls including beta endpoint access.

### Required Permissions

| Scope | Purpose |
| ----- | ------- |
| `DeviceManagementManagedDevices.ReadWrite.All` | Device management and remote actions |
| `DeviceManagementApps.ReadWrite.All` | App management |
| `DeviceManagementConfiguration.Read.All` | Configuration profile status |
| `User.Read.All` | User directory access |
| `Group.Read.All` | Group directory access |
| `GroupMember.Read.All` | Group membership enumeration |
| `Directory.Read.All` | License and directory details |
| `AuditLog.Read.All` | Sign-in logs and audit events |
| `RoleEligibilitySchedule.Read.Directory` | PIM eligible role discovery |
| `RoleAssignmentSchedule.ReadWrite.Directory` | PIM activation and deactivation requests |
| `RoleManagement.Read.Directory` | PIM role metadata and active assignment status |

## Device Actions

| Action | Description |
| ------ | ----------- |
| Sync | Triggers device check-in |
| Restart | Reboots the device |
| Rename | Changes the device name (applies on next sync) |
| Retire | Removes company data, keeps personal data |
| Wipe | Factory resets the device (double confirmation required) |

## Roadmap

- [ ] Webhook listener for real-time compliance change alerts
