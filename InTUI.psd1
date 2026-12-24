@{
    RootModule        = 'InTUI.psm1'
    ModuleVersion     = '1.1.0'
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
1.1.0
Security
- BitLocker recovery keys are no longer written to the local cache, and copies left by earlier versions are deleted at startup.
- Cached data is kept apart per tenant and account.
Fixed
- A failed connection to a saved tenant profile is no longer treated as connected.
- Assigning an app to a second group no longer removes the assignment made just before it.
- Escape on a Cancel menu now cancels.
- Defender health, Compliance Overview, script, remediation, baseline and configuration profile status now use the values Microsoft Graph returns.
- What's Applied and Assignment Conflicts honor exclusion groups and read every policy. What's Applied also follows nested groups.
- Dates are correct outside UTC and en-US, and future expiry dates are shown as dates.
- Search terms that contain &, #, + or % work.
- Negative Win32 error codes are recognized.
- Text in square brackets, such as [Prod] in a name or a parameter type in a script, is no longer removed.
- Items that share a name open the right item.
- Export-InTUIData reports an error instead of writing a partial file.
- Start-InTUI reconnects when TenantId, ClientId or Environment differs from the current session.
Added
- Tenant Profiles and Tenant Health in the main menu, under Session.
- Dependencies and supersedence for Win32 apps, in the app details menu.
Changed
- Log files go to the .intui_logs folder in your user profile instead of the current folder.
- App assignment asks for a group name, so groups beyond the first 50 can be found.
- Any change made through InTUI clears the cache.

1.0.4
- Added InTUI-branded WAM-free browser authentication with custom completion pages.
- Added PIM activation and deactivation confirmation pages after role-change reauthentication.
- Improved PIM deactivation handling with a minimum-age warning for recently activated roles.
- Added sovereign cloud-aware browser auth scope and authority handling.
- Expanded regression coverage for browser auth, PIM role changes, and Graph reconnect behavior.
'@
        }
    }
}
