#Requires -Modules Pester

BeforeAll {
    . "$PSScriptRoot/TestBootstrap.ps1"
    . $InTUITestBootstrap
    . "$ProjectRoot/Public/Connect-InTUI.ps1"
}

Describe 'Browser Auth Helpers' {
    BeforeEach {
        $script:Connected = $false
        $script:UseBrowserAuth = $false
        $script:CapturedBrowserScopes = $null
        $script:CapturedBrowserEnvironment = $null
        $script:CapturedBrowserTenant = $null
        $script:CapturedBrowserClientId = $null
        $script:CapturedBrowserOptions = $null
    }

    It 'Should have UseBrowserAuth parameter' {
        $cmd = Get-Command Connect-InTUIGraph
        $cmd.Parameters.ContainsKey('UseBrowserAuth') | Should -BeTrue
    }

    It 'Should route browser auth through the custom MSAL helper' {
        Mock Connect-MgGraph { throw 'Connect-MgGraph should not be called directly for browser auth' }
        Mock Connect-InTUIBrowserGraph {
            param($Scopes, $EnvironmentConfig, $TenantId, $ClientId, $Options)
            $script:CapturedBrowserScopes = $Scopes
            $script:CapturedBrowserEnvironment = $EnvironmentConfig.MgEnvironment
            $script:CapturedBrowserTenant = $TenantId
            $script:CapturedBrowserClientId = $ClientId
            $script:CapturedBrowserOptions = $Options
        }
        Mock Get-MgContext { return @{ TenantId = 'tenant-id'; Account = 'admin@contoso.com' } }

        $result = Connect-InTUIGraph -Environment 'Global' -TenantId 'tenant-id' -ClientId 'client-id' -UseBrowserAuth

        $result | Should -BeTrue
        $script:UseBrowserAuth | Should -BeTrue
        $script:CapturedBrowserScopes | Should -Contain 'DeviceManagementManagedDevices.ReadWrite.All'
        $script:CapturedBrowserEnvironment | Should -Be 'Global'
        $script:CapturedBrowserTenant | Should -Be 'tenant-id'
        $script:CapturedBrowserClientId | Should -Be 'client-id'
        $script:CapturedBrowserOptions | Should -BeNullOrEmpty
    }

    It 'Should reject conflicting delegated auth modes' {
        $script:UseBrowserAuth = $false
        Mock Connect-MgGraph { throw 'Connect-MgGraph should not be called when auth modes conflict' }
        Mock Connect-InTUIBrowserGraph { throw 'Connect-InTUIBrowserGraph should not be called when auth modes conflict' }
        Mock Write-InTUIText { }

        $result = Connect-InTUIGraph -Environment 'Global' -TenantId 'tenant-id' -UseDeviceCode -UseBrowserAuth

        $result | Should -BeFalse
        $script:UseBrowserAuth | Should -BeFalse
    }

    It 'Should reject conflicting delegated auth modes when reconnecting' {
        Mock Get-MgContext { return [pscustomobject]@{ Scopes = @('User.Read.All') } }

        { Reconnect-InTUIGraph -UseDeviceCode -UseBrowserAuth } |
            Should -Throw '*mutually exclusive*'
    }

    It 'Should default delegated Connect-InTUI calls to browser auth' {
        Mock Clear-Host { }
        Mock Show-InTUILoading { & $ScriptBlock }
        Mock Show-InTUIHeader { }
        Mock Show-InTUISuccess { }
        Mock Write-InTUIText { }
        Mock Connect-InTUIGraph {
            param($TenantId, $Environment, $UseBrowserAuth)
            $script:CapturedConnectTenantId = $TenantId
            $script:CapturedConnectEnvironment = $Environment
            $script:CapturedConnectUseBrowserAuth = $UseBrowserAuth
            $script:TenantId = 'tenant-id'
            $script:Account = 'admin@contoso.com'
            $script:ConnectionType = 'User'
            return $true
        }

        $result = Connect-InTUI -TenantId 'tenant-id'

        $result | Should -BeTrue
        $script:CapturedConnectTenantId | Should -Be 'tenant-id'
        $script:CapturedConnectEnvironment | Should -Be 'Global'
        $script:CapturedConnectUseBrowserAuth | Should -BeTrue
    }

    It 'Should convert delegated scopes to the selected cloud Graph resource' {
        $scopes = ConvertTo-InTUIBrowserAuthScope -Scopes @('User.Read.All', 'https://graph.microsoft.com/Group.Read.All') -EnvironmentConfig $script:CloudEnvironments['USGov']

        $scopes | Should -Contain 'https://graph.microsoft.us/User.Read.All'
        $scopes | Should -Contain 'https://graph.microsoft.com/Group.Read.All'
    }

    It 'Should render branded browser auth completion pages' {
        $successHtml = Get-InTUIBrowserAuthHtml -Type Success
        $errorHtml = Get-InTUIBrowserAuthHtml -Type Error

        $successHtml | Should -Match 'Authentication Successful - InTUI'
        $successHtml | Should -Match '\[ I N T U I \]'
        $successHtml | Should -Match '██╗███╗   ██╗████████╗██╗   ██╗██╗'
        $successHtml | Should -Match 'Intune Terminal User Interface'
        $errorHtml | Should -Match 'Authentication Failed - InTUI'
        $errorHtml | Should -Match '██╗███╗   ██╗████████╗██╗   ██╗██╗'
    }

    It 'Should render a separate browser page for successful PIM activation' {
        $successHtml = Get-InTUIBrowserAuthHtml -Type Success -Purpose PimActivation

        $successHtml | Should -Match 'PIM Activation Successful - InTUI'
        $successHtml | Should -Match 'PIM Activation Successful'
        $successHtml | Should -Match 'Your elevated session was refreshed'
        $successHtml | Should -Not -Match 'Authentication Successful'
    }

    It 'Should render a separate browser page for successful PIM deactivation' {
        $successHtml = Get-InTUIBrowserAuthHtml -Type Success -Purpose PimDeactivation

        $successHtml | Should -Match 'PIM Deactivation Successful - InTUI'
        $successHtml | Should -Match 'PIM Deactivation Successful'
        $successHtml | Should -Match 'reduced-privilege session was refreshed'
        $successHtml | Should -Not -Match 'PIM Activation Successful'
    }

    It 'Should resolve browser auth page intent from options' {
        $options = New-InTUIBrowserAuthOptions -SuccessPurpose PimDeactivation

        $successHtml = Resolve-InTUIBrowserAuthHtml -Type Success -Options $options
        $errorHtml = Resolve-InTUIBrowserAuthHtml -Type Error -Options $options

        $successHtml | Should -Match 'PIM Deactivation Successful'
        $errorHtml | Should -Match 'Authentication Failed'
    }

    It 'Should reject ad-hoc browser auth option objects' {
        { Resolve-InTUIBrowserAuthHtml -Type Success -Options ([pscustomobject]@{ SuccessPurpose = 'PimActivation' }) } |
            Should -Throw '*New-InTUIBrowserAuthOptions*'
    }

    It 'Should reject invalid browser auth option purposes' {
        $options = New-InTUIBrowserAuthOptions
        $options.SuccessPurpose = 'TypoPurpose'

        { Resolve-InTUIBrowserAuthHtml -Type Success -Options $options } |
            Should -Throw "*invalid purpose 'TypoPurpose'*"
    }

    It 'Should compile and load the embedded browser auth helper' {
        $originalReady = $script:InTUIBrowserAuthHelperReady
        $originalType = $script:InTUIBrowserAuthHelperType

        $script:InTUIBrowserAuthHelperReady = $false
        $script:InTUIBrowserAuthHelperType = $null

        try {
            { Initialize-InTUIBrowserAuthHelper } | Should -Not -Throw

            $script:InTUIBrowserAuthHelperReady | Should -BeTrue
            $script:InTUIBrowserAuthHelperType | Should -Not -BeNullOrEmpty
            $script:InTUIBrowserAuthHelperType.GetMethod('GetAccessToken') | Should -Not -BeNullOrEmpty
            $script:InTUIBrowserAuthHelperType.GetMethod('GetAccessTokenWithClaims') | Should -Not -BeNullOrEmpty
        }
        finally {
            $script:InTUIBrowserAuthHelperReady = $originalReady
            $script:InTUIBrowserAuthHelperType = $originalType
        }
    }

    It 'Should prefer PowerShell Core browser auth dependencies on PowerShell Core' {
        $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
        $corePath = Join-Path $tempRoot 'Dependencies/Core/Microsoft.Identity.Client.dll'
        $desktopPath = Join-Path $tempRoot 'Dependencies/Desktop/Microsoft.Identity.Client.dll'

        try {
            New-Item -ItemType Directory -Path (Split-Path $corePath) -Force | Out-Null
            New-Item -ItemType Directory -Path (Split-Path $desktopPath) -Force | Out-Null
            Set-Content -Path $corePath -Value 'core'
            Set-Content -Path $desktopPath -Value 'desktop'

            $selectedPath = Get-InTUIBrowserAuthDependencyPath -ModuleBase $tempRoot -FileName 'Microsoft.Identity.Client.dll'

            if ($PSVersionTable.PSEdition -eq 'Core') {
                $selectedPath | Should -Be $corePath
            }
            else {
                $selectedPath | Should -Be $desktopPath
            }
        }
        finally {
            Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Should connect Graph with the acquired browser access token' {
        Mock Get-InTUIBrowserAccessToken { return 'token-value' }
        Mock Disconnect-MgGraph { }
        Mock Connect-MgGraph {
            param($AccessToken, $NoWelcome, $Environment)
            $script:CapturedAccessToken = $AccessToken
            $script:CapturedAccessTokenEnvironment = $Environment
            $script:CapturedAccessTokenNoWelcome = $NoWelcome
        }

        Connect-InTUIBrowserGraph -Scopes @('User.Read.All') -EnvironmentConfig $script:CloudEnvironments['USGov'] -TenantId 'tenant-id'

        $script:CapturedAccessToken | Should -BeOfType ([securestring])
        $script:CapturedAccessTokenEnvironment | Should -Be 'USGov'
        $script:CapturedAccessTokenNoWelcome | Should -BeTrue
    }

    It 'Should preserve the current Graph context when browser token acquisition fails' {
        Mock Get-InTUIBrowserAccessToken { throw 'cancelled' }
        Mock Disconnect-MgGraph { throw 'Disconnect-MgGraph should not run before a browser token is acquired' }
        Mock Connect-MgGraph { throw 'Connect-MgGraph should not run when browser token acquisition fails' }

        { Connect-InTUIBrowserGraph -Scopes @('User.Read.All') -EnvironmentConfig $script:CloudEnvironments['Global'] -TenantId 'tenant-id' } |
            Should -Throw '*cancelled*'

        Should -Invoke Disconnect-MgGraph -Times 0 -Exactly
        Should -Invoke Connect-MgGraph -Times 0 -Exactly
    }

    It 'Should use a process-wide assembly resolver sentinel across module reloads' {
        $state = Get-InTUIBrowserAuthAssemblyResolverState
        $originalMap = $state.AssemblyMap
        $originalRegistered = $state.Registered
        $originalScriptRegistered = $script:InTUIBrowserAuthAssemblyResolverRegistered

        $state.AssemblyMap = @{}
        $state.Registered = $true
        $script:InTUIBrowserAuthAssemblyResolverRegistered = $false

        try {
            Register-InTUIBrowserAuthAssemblyResolver -AssemblyPaths @([System.Management.Automation.PSObject].Assembly.Location)

            $state.Registered | Should -BeTrue
            $script:InTUIBrowserAuthAssemblyResolverRegistered | Should -BeTrue
        }
        finally {
            $state.AssemblyMap = $originalMap
            $state.Registered = $originalRegistered
            $script:InTUIBrowserAuthAssemblyResolverRegistered = $originalScriptRegistered
        }
    }
}
