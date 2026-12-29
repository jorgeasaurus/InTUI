#Requires -Modules Pester

BeforeAll {
    . "$PSScriptRoot/TestBootstrap.ps1"
    . $InTUITestBootstrap
    . "$ProjectRoot/Public/Connect-InTUI.ps1"

    function Start-InTUITestBrowserAuthCallback {
        param(
            [Parameter(Mandatory)]
            [string]$AuthorizeUri,

            [Parameter()]
            [string]$Code = 'auth-code'
        )

        $uri = [uri]$AuthorizeUri
        $query = @{}
        foreach ($pair in $uri.Query.TrimStart('?') -split '&') {
            $parts = $pair -split '=', 2
            $query[$parts[0]] = [System.Net.WebUtility]::UrlDecode($parts[1])
        }

        $callbackUri = "$($query['redirect_uri'])?code=$Code&state=$($query['state'])"
        $script:BrowserAuthHttpClient = [System.Net.Http.HttpClient]::new()
        $script:BrowserAuthResponseTask = $script:BrowserAuthHttpClient.GetStringAsync($callbackUri)
    }
}

Describe 'Browser Auth Helpers' {
    BeforeEach {
        $script:Connected = $false
        $script:UseBrowserAuth = $false
        $script:CapturedBrowserScopes = $null
        $script:CapturedBrowserEnvironment = $null
        $script:CapturedBrowserTenant = $null
        $script:CapturedBrowserClientId = $null
        $script:CapturedBrowserSuccessContent = $null
        $script:CapturedBrowserErrorContent = $null
    }

    It 'Should have UseBrowserAuth parameter' {
        $cmd = Get-Command Connect-InTUIGraph
        $cmd.Parameters.ContainsKey('UseBrowserAuth') | Should -BeTrue
    }

    It 'Should route delegated auth through the custom browser auth helper by default' {
        Mock Connect-MgGraph { throw 'Connect-MgGraph should not be called directly for browser auth' }
        Mock Connect-InTUIBrowserGraph {
            param($Scopes, $EnvironmentConfig, $TenantId, $ClientId, $SuccessContent, $ErrorContent)
            $script:CapturedBrowserScopes = $Scopes
            $script:CapturedBrowserEnvironment = $EnvironmentConfig.MgEnvironment
            $script:CapturedBrowserTenant = $TenantId
            $script:CapturedBrowserClientId = $ClientId
            $script:CapturedBrowserSuccessContent = $SuccessContent
            $script:CapturedBrowserErrorContent = $ErrorContent
        }
        Mock Get-MgContext { return @{ TenantId = 'tenant-id'; Account = 'admin@contoso.com' } }

        $result = Connect-InTUIGraph -Environment 'Global' -TenantId 'tenant-id' -ClientId 'client-id'

        $result | Should -BeTrue
        $script:UseBrowserAuth | Should -BeTrue
        $script:CapturedBrowserScopes | Should -Contain 'DeviceManagementManagedDevices.ReadWrite.All'
        $script:CapturedBrowserEnvironment | Should -Be 'Global'
        $script:CapturedBrowserTenant | Should -Be 'tenant-id'
        $script:CapturedBrowserClientId | Should -Be 'client-id'
        $script:CapturedBrowserSuccessContent | Should -BeNullOrEmpty
        $script:CapturedBrowserErrorContent | Should -BeNullOrEmpty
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

    It 'Should not disconnect the current context before browser reconnect succeeds' {
        Mock Get-MgContext { return [pscustomobject]@{ Scopes = @('User.Read.All') } }
        Mock Disconnect-MgGraph { throw 'Reconnect-InTUIGraph should not disconnect before browser token handoff' }
        Mock Connect-InTUIGraph { return $false }

        $result = Reconnect-InTUIGraph -UseBrowserAuth

        $result | Should -BeFalse
        Should -Invoke Disconnect-MgGraph -Times 0 -Exactly
        Should -Invoke Connect-InTUIGraph -Times 1 -Exactly -ParameterFilter {
            $UseBrowserAuth -and -not $UseDeviceCode
        }
    }

    It 'Should let lower Graph connection default delegated Connect-InTUI calls to browser auth' {
        Mock Clear-Host { }
        Mock Show-InTUILoading { & $ScriptBlock }
        Mock Show-InTUIHeader { }
        Mock Show-InTUISuccess { }
        Mock Write-InTUIText { }
        Mock Connect-InTUIGraph {
            param($TenantId, $Environment, [switch]$UseBrowserAuth)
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
        $script:CapturedConnectUseBrowserAuth | Should -BeFalse
    }

    It 'Should convert delegated scopes to the selected cloud Graph resource' {
        $scopes = ConvertTo-InTUIBrowserAuthScope -Scopes @('User.Read.All', 'https://graph.microsoft.com/Group.Read.All') -EnvironmentConfig $script:CloudEnvironments['USGov']

        $scopes | Should -Contain 'https://graph.microsoft.us/User.Read.All'
        $scopes | Should -Contain 'https://graph.microsoft.com/Group.Read.All'
    }

    It 'Should pass OIDC reserved scopes through without Graph resource prefixing' {
        $scopes = ConvertTo-InTUIBrowserAuthScope -Scopes @('openid', 'profile', 'offline_access', 'email', 'User.Read') -EnvironmentConfig $script:CloudEnvironments['Global']

        $scopes | Should -Contain 'openid'
        $scopes | Should -Contain 'profile'
        $scopes | Should -Contain 'offline_access'
        $scopes | Should -Contain 'email'
        $scopes | Should -Contain 'https://graph.microsoft.com/User.Read'
    }

    It 'Should create a deterministic PKCE code challenge' {
        $challenge = New-InTUIBrowserAuthCodeChallenge -Verifier 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'

        $challenge | Should -Be 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM'
    }

    It 'Should render branded browser auth completion pages' {
        $successHtml = Get-InTUIBrowserAuthHtml -Type Success
        $errorHtml = Get-InTUIBrowserAuthHtml -Type Error

        $successHtml | Should -Match 'Authentication Successful - InTUI'
        $successHtml | Should -Match '\[ I N T U I \]'
        $successHtml | Should -Match "v$([regex]::Escape($script:InTUIVersion))"
        $successHtml | Should -Match '██╗███╗   ██╗████████╗██╗   ██╗██╗'
        $successHtml | Should -Match 'Intune Terminal User Interface'
        $errorHtml | Should -Match 'Authentication Failed - InTUI'
        $errorHtml | Should -Match '██╗███╗   ██╗████████╗██╗   ██╗██╗'
    }

    It 'Should render supplied browser auth success content' {
        $content = New-InTUIBrowserAuthPageContent `
            -Title 'PIM Activation Successful - InTUI' `
            -Heading 'PIM Activation Successful' `
            -Message 'Your elevated session was refreshed.'
        $successHtml = Get-InTUIBrowserAuthHtml -Type Success -Content $content

        $successHtml | Should -Match 'PIM Activation Successful - InTUI'
        $successHtml | Should -Match 'PIM Activation Successful'
        $successHtml | Should -Match 'Your elevated session was refreshed'
        $successHtml | Should -Not -Match 'Authentication Successful'
    }

    It 'Should render different supplied browser auth success content' {
        $content = New-InTUIBrowserAuthPageContent `
            -Title 'PIM Deactivation Successful - InTUI' `
            -Heading 'PIM Deactivation Successful' `
            -Message 'Your reduced-privilege session was refreshed.'
        $successHtml = Get-InTUIBrowserAuthHtml -Type Success -Content $content

        $successHtml | Should -Match 'PIM Deactivation Successful - InTUI'
        $successHtml | Should -Match 'PIM Deactivation Successful'
        $successHtml | Should -Match 'reduced-privilege session was refreshed'
        $successHtml | Should -Not -Match 'PIM Activation Successful'
    }

    It 'Should resolve browser auth page content from explicit content parameters' {
        $successContent = New-InTUIBrowserAuthPageContent `
            -Title 'Custom Success - InTUI' `
            -Heading 'Custom Success' `
            -Message 'Done.'
        $successHtml = Resolve-InTUIBrowserAuthHtml -Type Success -SuccessContent $successContent
        $errorHtml = Resolve-InTUIBrowserAuthHtml -Type Error

        $successHtml | Should -Match 'Custom Success'
        $errorHtml | Should -Match 'Authentication Failed'
    }

    It 'Should reject incomplete browser auth page content' {
        { Resolve-InTUIBrowserAuthHtml -Type Success -SuccessContent ([pscustomobject]@{ Title = 'Title'; Heading = ''; Message = 'Message' }) } |
            Should -Throw '*missing Heading*'
    }

    It 'Should HTML-encode supplied browser auth page content' {
        $content = New-InTUIBrowserAuthPageContent `
            -Title 'Custom <Success> - InTUI' `
            -Heading 'Custom <Success>' `
            -Message 'Return to InTUI & continue.'

        $successHtml = Get-InTUIBrowserAuthHtml -Type Success -Content $content

        $successHtml | Should -Match 'Custom &lt;Success&gt; - InTUI'
        $successHtml | Should -Match 'Return to InTUI &amp; continue.'
        $successHtml | Should -Not -Match '<Success>'
    }

    It 'Should connect Graph with the acquired browser access token' {
        Mock Get-InTUIBrowserAccessToken { return 'token-value' }
        Mock Disconnect-MgGraph { throw 'Connect-InTUIBrowserGraph should not disconnect the current context before token handoff' }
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
        Should -Invoke Disconnect-MgGraph -Times 0 -Exactly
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

    It 'Should add claims challenges to the authorization request' {
        $claims = '{"access_token":{"xms_cc":{"values":["cp1"]}}}'
        $uri = New-InTUIBrowserAuthAuthorizeUri `
            -AuthorityHost 'https://login.microsoftonline.com' `
            -TenantSegment 'contoso.onmicrosoft.com' `
            -ClientId 'client-id' `
            -RedirectUri 'http://localhost:12345/' `
            -Scopes @('https://graph.microsoft.com/User.Read') `
            -State 'state' `
            -CodeChallenge 'challenge' `
            -Claims $claims
        $query = ([uri]$uri).Query.TrimStart('?')

        $query | Should -Match 'claims='
        [uri]::UnescapeDataString(($query -split 'claims=')[1]) | Should -Be $claims
    }

    It 'Should show the success page only after token exchange succeeds' {
        Mock Start-InTUIBrowserAuthRequest {
            param($Uri)
            Start-InTUITestBrowserAuthCallback -AuthorizeUri $Uri
        }
        Mock Invoke-InTUIBrowserAuthTokenRequest { return @{ access_token = 'token-value' } }

        $token = Get-InTUIBrowserAccessToken -Scopes @('User.Read') -EnvironmentConfig $script:CloudEnvironments['Global'] -TenantId 'tenant-id'
        $html = $script:BrowserAuthResponseTask.GetAwaiter().GetResult()

        $token | Should -Be 'token-value'
        $html | Should -Match 'Authentication Successful'
        $html | Should -Not -Match 'Authentication Failed'
    }

    It 'Should show the error page when token exchange fails after callback' {
        Mock Start-InTUIBrowserAuthRequest {
            param($Uri)
            Start-InTUITestBrowserAuthCallback -AuthorizeUri $Uri
        }
        Mock Invoke-InTUIBrowserAuthTokenRequest { throw 'token exchange failed' }

        { Get-InTUIBrowserAccessToken -Scopes @('User.Read') -EnvironmentConfig $script:CloudEnvironments['Global'] -TenantId 'tenant-id' } |
            Should -Throw '*token exchange failed*'
        $html = $script:BrowserAuthResponseTask.GetAwaiter().GetResult()

        $html | Should -Match 'Authentication Failed'
        $html | Should -Not -Match 'Authentication Successful'
    }

    It 'Should ignore stray /favicon.ico requests and wait for the OAuth callback' {
        Mock Start-InTUIBrowserAuthRequest {
            param($Uri)
            $parsed = [uri]$Uri
            $query = @{}
            foreach ($pair in $parsed.Query.TrimStart('?') -split '&') {
                $parts = $pair -split '=', 2
                $query[$parts[0]] = [System.Net.WebUtility]::UrlDecode($parts[1])
            }

            $base = $query['redirect_uri'].TrimEnd('/')
            $callbackUrl = "$base/?code=auth-code&state=$($query['state'])"
            $ps = [powershell]::Create()
            $null = $ps.AddScript({
                param($FaviconUrl, $CallbackUrl)
                $client = [System.Net.Http.HttpClient]::new()
                try {
                    $faviconResp = $client.GetAsync($FaviconUrl).GetAwaiter().GetResult()
                    $html = $client.GetStringAsync($CallbackUrl).GetAwaiter().GetResult()
                    [pscustomobject]@{
                        FaviconStatus = [int]$faviconResp.StatusCode
                        Html          = $html
                    }
                }
                finally {
                    $client.Dispose()
                }
            }).AddArgument("$base/favicon.ico").AddArgument($callbackUrl)
            $script:FaviconAsyncPs = $ps
            $script:FaviconAsyncHandle = $ps.BeginInvoke()
        }
        Mock Invoke-InTUIBrowserAuthTokenRequest { return @{ access_token = 'token-after-favicon'; refresh_token = 'refresh-1'; expires_in = 3600 } }

        try {
            $token = Get-InTUIBrowserAccessToken -Scopes @('User.Read') -EnvironmentConfig $script:CloudEnvironments['Global'] -TenantId 'tenant-id'
            $callbackResult = $script:FaviconAsyncPs.EndInvoke($script:FaviconAsyncHandle)[0]
        }
        finally {
            if ($script:FaviconAsyncPs) {
                $script:FaviconAsyncPs.Dispose()
                $script:FaviconAsyncPs = $null
            }
        }

        $token | Should -Be 'token-after-favicon'
        $callbackResult.FaviconStatus | Should -Be 404
        $callbackResult.Html | Should -Match 'Authentication Successful'
    }

    It 'Should request offline_access and store browser refresh session state' {
        $script:CapturedAuthorizeUri = $null
        Clear-InTUIBrowserAuthSession

        Mock Start-InTUIBrowserAuthRequest {
            param($Uri)
            $script:CapturedAuthorizeUri = $Uri
            Start-InTUITestBrowserAuthCallback -AuthorizeUri $Uri
        }
        Mock Invoke-InTUIBrowserAuthTokenRequest {
            return @{
                access_token  = 'initial-token'
                refresh_token = 'refresh-secret-1'
                expires_in    = 3600
            }
        }

        $token = Get-InTUIBrowserAccessToken -Scopes @('User.Read') -EnvironmentConfig $script:CloudEnvironments['Global'] -TenantId 'tenant-id'

        $token | Should -Be 'initial-token'
        [uri]::UnescapeDataString($script:CapturedAuthorizeUri) | Should -Match 'offline_access'
        $script:BrowserAuthSession | Should -Not -BeNullOrEmpty
        $script:BrowserAuthSession.RefreshToken | Should -BeOfType ([securestring])
    }

    It 'Should refresh expiring browser access token using stored refresh_token' {
        $script:GraphAuthMode = 'BrowserAuth'
        $script:CapturedRefreshBody = $null
        $script:CapturedRefreshedToken = $null

        Set-InTUIBrowserAuthSession `
            -TokenResponse ([pscustomobject]@{ refresh_token = 'refresh-old'; expires_in = 60 }) `
            -Scopes @('https://graph.microsoft.com/User.Read', 'offline_access') `
            -EnvironmentConfig $script:CloudEnvironments['Global'] `
            -TenantId 'tenant-id' `
            -ClientId 'client-id'

        Mock Invoke-InTUIBrowserAuthTokenRequest {
            param($EnvironmentConfig, $TenantId, $Body)
            $script:CapturedRefreshBody = $Body
            return @{
                access_token  = 'refreshed-access-token'
                refresh_token = 'refresh-new'
                expires_in    = 3600
            }
        }
        Mock Connect-MgGraph {
            param($AccessToken, $NoWelcome, $Environment)
            $script:CapturedRefreshedToken = $AccessToken
        }

        $refreshed = Update-InTUIBrowserGraphTokenIfNeeded

        $refreshed | Should -BeTrue
        $script:CapturedRefreshBody.grant_type | Should -Be 'refresh_token'
        $script:CapturedRefreshBody.refresh_token | Should -Be 'refresh-old'
        $script:CapturedRefreshedToken | Should -BeOfType ([securestring])
        [System.Net.NetworkCredential]::new('', $script:CapturedRefreshedToken).Password | Should -Be 'refreshed-access-token'
    }

    It 'Should use xdg-open on Linux when launching browser authentication' -Skip:(-not $IsLinux) {
        $script:StartedFilePath = $null
        $script:StartedArgs = $null

        Mock Get-Command {
            param($Name)
            if ($Name -eq 'xdg-open') {
                return [pscustomobject]@{ Source = '/usr/bin/xdg-open' }
            }
            return $null
        }
        Mock Start-Process {
            param($FilePath, $ArgumentList)
            $script:StartedFilePath = $FilePath
            $script:StartedArgs = $ArgumentList
        }

        Start-InTUIBrowserAuthRequest -Uri 'https://login.microsoftonline.com/common/oauth2/v2.0/authorize?test=1'

        $script:StartedFilePath | Should -Be '/usr/bin/xdg-open'
        $script:StartedArgs | Should -Contain 'https://login.microsoftonline.com/common/oauth2/v2.0/authorize?test=1'
    }
}
