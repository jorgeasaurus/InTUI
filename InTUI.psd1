@{
    RootModule        = 'InTUI.psm1'
    ModuleVersion     = '1.0.2'
    GUID              = 'bec8fb22-9b4e-4ae9-900c-6d7aac7ec498'
    Author            = 'jorgeasaurus'
    CompanyName       = 'Unknown'
    Copyright         = '(c) jorgeasaurus. All rights reserved.'
    Description       = 'Intune TUI - A terminal UI for Microsoft Intune management via Graph API'
    PowerShellVersion = '7.2'
    RequiredModules   = @(
        'Microsoft.Graph.Authentication'
    )
    FunctionsToExport = @(
        'Start-InTUI',
        'Connect-InTUI',
        'Export-InTUIData'
    )
    CmdletsToExport   = @()
    VariablesToExport  = @()
    AliasesToExport   = @('intui')
    PrivateData       = @{
        PSData = @{
            Tags         = @('Intune', 'Graph', 'TUI', 'Terminal', 'ANSI', 'Microsoft', 'Endpoint', 'Management')
            LicenseUri   = 'https://github.com/jorgeasaurus/InTUI/blob/main/LICENSE'
            ProjectUri   = 'https://github.com/jorgeasaurus/InTUI'
            ReleaseNotes = @'
1.0.2
- Added delegated Entra ID PIM role activation and deactivation flows from the Security view.
- Reauthenticated Microsoft Graph automatically after successful PIM activation and added delegated Intune read scopes needed for refreshed user sessions.
- Labeled already-active eligible roles and showed active-role expiry details in the PIM activation picker.
- Added a Session view for inspecting the current Graph account, auth type, tenant, and scopes.
- Reduced repeated Intune authorization noise on the dashboard to a single actionable warning.
- Removed Bookmarks, Command Palette, and Script Recording from the product surface, including hidden implementations and stale help text.
- Simplified help content by dropping non-working shortcut guidance and keeping only supported navigation instructions.
- Updated documentation to cover the delegated-user versus app-registration Intune authorization gap and the current workarounds.
- Added and updated regression coverage for PIM activation/deactivation, reauthentication, active-role labeling, expiry summaries, dashboard auth warnings, and TUI rendering stability.
'@
        }
    }
}
