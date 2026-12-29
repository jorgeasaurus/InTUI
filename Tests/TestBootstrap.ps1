$InTUITestBootstrap = {
    $ProjectRoot = Split-Path -Parent $PSScriptRoot
    Set-Variable -Name ProjectRoot -Value $ProjectRoot -Scope Script

    $manifest = Import-PowerShellDataFile -Path (Join-Path $ProjectRoot 'InTUI.psd1')
    $script:InTUIVersion = $manifest.ModuleVersion.ToString()
    $script:PageSize = 50
    $script:Connected = $false
    $script:CloudEnvironment = 'Global'
    $script:GraphAuthMode = 'BrowserAuth'

    $script:CloudEnvironments = @{
        'Global' = @{
            GraphBaseUrl  = 'https://graph.microsoft.com/v1.0'
            GraphBetaUrl  = 'https://graph.microsoft.com/beta'
            GraphAuthScopeBase = 'https://graph.microsoft.com'
            AuthorityHost = 'https://login.microsoftonline.com'
            MgEnvironment = 'Global'
            Label         = 'Commercial / GCC (Global)'
        }
        'USGov' = @{
            GraphBaseUrl  = 'https://graph.microsoft.us/v1.0'
            GraphBetaUrl  = 'https://graph.microsoft.us/beta'
            GraphAuthScopeBase = 'https://graph.microsoft.us'
            AuthorityHost = 'https://login.microsoftonline.us'
            MgEnvironment = 'USGov'
            Label         = 'US Government (GCC High)'
        }
        'USGovDoD' = @{
            GraphBaseUrl  = 'https://dod-graph.microsoft.us/v1.0'
            GraphBetaUrl  = 'https://dod-graph.microsoft.us/beta'
            GraphAuthScopeBase = 'https://dod-graph.microsoft.us'
            AuthorityHost = 'https://login.microsoftonline.us'
            MgEnvironment = 'USGovDoD'
            Label         = 'US Government (DoD)'
        }
        'China' = @{
            GraphBaseUrl  = 'https://microsoftgraph.chinacloudapi.cn/v1.0'
            GraphBetaUrl  = 'https://microsoftgraph.chinacloudapi.cn/beta'
            GraphAuthScopeBase = 'https://microsoftgraph.chinacloudapi.cn'
            AuthorityHost = 'https://login.chinacloudapi.cn'
            MgEnvironment = 'China'
            Label         = 'China (21Vianet)'
        }
    }

    $script:GraphBaseUrl = $script:CloudEnvironments['Global'].GraphBaseUrl
    $script:GraphBetaUrl = $script:CloudEnvironments['Global'].GraphBetaUrl

    function Invoke-MgGraphRequest {
        param($Uri, $Method, $OutputType, $Body, $ContentType, $Headers)
        return @{ value = @() }
    }

    function Connect-MgGraph {
        param(
            [string[]]$Scopes,
            [switch]$NoWelcome,
            [string]$Environment,
            [string]$TenantId,
            [string]$ContextScope,
            [switch]$UseDeviceCode,
            [securestring]$AccessToken,
            [System.Management.Automation.PSCredential]$ClientSecretCredential
        )
    }

    function Disconnect-MgGraph {
        param()
    }

    function Get-MgContext {
        return $null
    }

    . "$ProjectRoot/Private/AnsiPalette.ps1"
    . "$ProjectRoot/Private/AnsiGradient.ps1"
    . "$ProjectRoot/Private/AnsiWidth.ps1"
    . "$ProjectRoot/Private/AnsiCapability.ps1"
    . "$ProjectRoot/Private/BrowserAuthPages.ps1"
    . "$ProjectRoot/Private/BrowserAuth.ps1"
    . "$ProjectRoot/Private/RenderPanel.ps1"
    . "$ProjectRoot/Private/RenderTable.ps1"
    . "$ProjectRoot/Private/Logging.ps1"
    . "$ProjectRoot/Private/UIHelpers.ps1"
    . "$ProjectRoot/Private/InputPrompt.ps1"
    . "$ProjectRoot/Private/RenderMenuBox.ps1"
    . "$ProjectRoot/Private/MenuClassic.ps1"
    . "$ProjectRoot/Private/ConnectionWizard.ps1"
    . "$ProjectRoot/Private/MenuArrowSingle.ps1"
    . "$ProjectRoot/Private/MenuArrowMulti.ps1"
    . "$ProjectRoot/Private/GraphAuthMode.ps1"
    . "$ProjectRoot/Private/GraphHelpers.ps1"
    . "$ProjectRoot/Private/Configuration.ps1"
    . "$ProjectRoot/Private/Cache.ps1"
    . "$ProjectRoot/Private/ErrorCodeLookup.ps1"
    . "$ProjectRoot/Private/AssignmentConflicts.ps1"
    . "$ProjectRoot/Private/BulkOperations.ps1"
    . "$ProjectRoot/Private/TenantProfiles.ps1"
    . "$ProjectRoot/Private/ReportHelpers.ps1"
    . "$ProjectRoot/Private/AppIntentHelpers.ps1"
    . "$ProjectRoot/Private/PimRoleActivation.ps1"
    . "$ProjectRoot/Private/PimRoleChange.ps1"
    . "$ProjectRoot/Private/GlobalSearch.ps1"

    . "$ProjectRoot/Views/Apps.ps1"
    . "$ProjectRoot/Views/AppProtection.ps1"
    . "$ProjectRoot/Views/CompliancePolicies.ps1"
    . "$ProjectRoot/Views/ConditionalAccess.ps1"
    . "$ProjectRoot/Views/Dashboard.ps1"
    . "$ProjectRoot/Views/Enrollment.ps1"
    . "$ProjectRoot/Views/Groups.ps1"
    . "$ProjectRoot/Views/PimRoleActivation.ps1"
    . "$ProjectRoot/Views/Security.ps1"
    . "$ProjectRoot/Views/Devices.ps1"
    . "$ProjectRoot/Views/Scripts.ps1"
    . "$ProjectRoot/Views/Users.ps1"
    . "$ProjectRoot/Views/WhatsApplied.ps1"

    # Tests must not read or write the real cache, and most of them expect every request to be sent
    $script:CacheEnabled = $false
}

$null = $InTUITestBootstrap
