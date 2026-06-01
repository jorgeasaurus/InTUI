#Requires -Version 7.2
#Requires -Modules Microsoft.Graph.Authentication

# InTUI - Intune Terminal User Interface
# A custom ANSI-based TUI for Microsoft Intune management

$script:InTUIVersion = try {
    (Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'InTUI.psd1')).ModuleVersion.ToString()
}
catch {
    '0.0.0'
}
$script:PageSize = 50
$script:Connected = $false
$script:CloudEnvironment = 'Global'
$script:GraphAuthMode = 'BrowserAuth'

# Cache settings
$script:CachePath = Join-Path $HOME '.intui_cache'
$script:CacheEnabled = $true
$script:CacheTTL = 300  # 5 minutes default

# Navigation history
$script:HistoryPath = Join-Path $HOME '.intui_history.json'

# Cloud environment definitions
# GCC uses worldwide endpoints; GCC High uses graph.microsoft.us
# See: https://learn.microsoft.com/en-us/graph/deployments
$script:CloudEnvironments = @{
    'Global' = @{
        GraphBaseUrl = 'https://graph.microsoft.com/v1.0'
        GraphBetaUrl = 'https://graph.microsoft.com/beta'
        GraphAuthScopeBase = 'https://graph.microsoft.com'
        AuthorityHost = 'https://login.microsoftonline.com'
        MgEnvironment = 'Global'
        Label = 'Commercial / GCC (Global)'
    }
    'USGov' = @{
        GraphBaseUrl = 'https://graph.microsoft.us/v1.0'
        GraphBetaUrl = 'https://graph.microsoft.us/beta'
        GraphAuthScopeBase = 'https://graph.microsoft.us'
        AuthorityHost = 'https://login.microsoftonline.us'
        MgEnvironment = 'USGov'
        Label = 'US Government (GCC High)'
    }
    'USGovDoD' = @{
        GraphBaseUrl = 'https://dod-graph.microsoft.us/v1.0'
        GraphBetaUrl = 'https://dod-graph.microsoft.us/beta'
        GraphAuthScopeBase = 'https://dod-graph.microsoft.us'
        AuthorityHost = 'https://login.microsoftonline.us'
        MgEnvironment = 'USGovDoD'
        Label = 'US Government (DoD)'
    }
    'China' = @{
        GraphBaseUrl = 'https://microsoftgraph.chinacloudapi.cn/v1.0'
        GraphBetaUrl = 'https://microsoftgraph.chinacloudapi.cn/beta'
        GraphAuthScopeBase = 'https://microsoftgraph.chinacloudapi.cn'
        AuthorityHost = 'https://login.chinacloudapi.cn'
        MgEnvironment = 'China'
        Label = 'China (21Vianet)'
    }
}

$script:GraphBaseUrl = $script:CloudEnvironments['Global'].GraphBaseUrl
$script:GraphBetaUrl = $script:CloudEnvironments['Global'].GraphBetaUrl

foreach ($folder in 'Private', 'Public', 'Views') {
    foreach ($file in Get-ChildItem -Path "$PSScriptRoot/$folder/*.ps1" -ErrorAction SilentlyContinue) {
        try {
            . $file.FullName
        }
        catch {
            Write-Error "Failed to import $($file.FullName): $_"
        }
    }
}

# Cache capability detection at module load
$script:HasArrowKeySupport = Test-InTUIArrowKeySupport
$script:HasTrueColorSupport = Test-InTUITrueColorSupport

New-Alias -Name 'intui' -Value 'Start-InTUI' -Force

Export-ModuleMember -Function 'Start-InTUI', 'Connect-InTUI', 'Export-InTUIData' -Alias 'intui'
