function New-InTUIBrowserAuthCodeVerifier {
    [CmdletBinding()]
    param()

    $bytes = [byte[]]::new(32)
    [System.Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
    return [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function New-InTUIBrowserAuthCodeChallenge {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Verifier
    )

    $hash = [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($Verifier))
    return [Convert]::ToBase64String($hash).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function Get-InTUIBrowserAuthFreePort {
    [CmdletBinding()]
    param()

    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    try {
        return $listener.LocalEndpoint.Port
    }
    finally {
        $listener.Stop()
    }
}

function ConvertTo-InTUIBrowserAuthScope {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Scopes,

        [Parameter(Mandatory)]
        [hashtable]$EnvironmentConfig
    )

    $scopeBase = $EnvironmentConfig.GraphAuthScopeBase
    if ([string]::IsNullOrWhiteSpace([string]$scopeBase)) {
        $scopeBase = ($EnvironmentConfig.GraphBaseUrl -replace '/v1\.0$', '' -replace '/beta$', '')
    }

    $passthroughScopes = @('openid', 'profile', 'offline_access', 'email')
    return @($Scopes | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object {
        $scope = [string]$_
        if ($scope -match '^https://' -or $scope -in $passthroughScopes) {
            $scope
        }
        else {
            "$($scopeBase.TrimEnd('/'))/$scope"
        }
    } | Select-Object -Unique)
}

function New-InTUIBrowserAuthOptions {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$SuccessPurpose = 'Authentication',

        [Parameter()]
        [string]$ErrorPurpose = 'Authentication'
    )

    Assert-InTUIBrowserAuthPurpose -Purpose $SuccessPurpose
    Assert-InTUIBrowserAuthPurpose -Purpose $ErrorPurpose

    $options = [pscustomobject]@{
        SuccessPurpose = $SuccessPurpose
        ErrorPurpose   = $ErrorPurpose
    }
    $options.PSObject.TypeNames.Insert(0, 'InTUI.BrowserAuthOptions')
    return $options
}

function Get-InTUIBrowserAuthOptionPurpose {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Success', 'Error')]
        [string]$Type,

        [Parameter()]
        [object]$Options
    )

    if ($null -eq $Options) {
        return 'Authentication'
    }

    if ($Options.PSObject.TypeNames -notcontains 'InTUI.BrowserAuthOptions') {
        throw 'Browser auth options must be created with New-InTUIBrowserAuthOptions.'
    }

    $propertyName = if ($Type -eq 'Success') { 'SuccessPurpose' } else { 'ErrorPurpose' }
    $purpose = [string]$Options.$propertyName
    try {
        Assert-InTUIBrowserAuthPurpose -Purpose $purpose
    }
    catch {
        throw "Browser auth option '$propertyName' has invalid purpose '$purpose'."
    }

    return $purpose
}

function Resolve-InTUIBrowserAuthHtml {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Success', 'Error')]
        [string]$Type,

        [Parameter()]
        [object]$Options
    )

    $purpose = Get-InTUIBrowserAuthOptionPurpose -Type $Type -Options $Options
    return Get-InTUIBrowserAuthHtml -Type $Type -Purpose $purpose
}

function Invoke-InTUIBrowserAuthTokenRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$EnvironmentConfig,

        [Parameter()]
        [string]$TenantId,

        [Parameter(Mandatory)]
        [hashtable]$Body
    )

    $authorityHost = if ([string]::IsNullOrWhiteSpace([string]$EnvironmentConfig.AuthorityHost)) {
        'https://login.microsoftonline.com'
    }
    else {
        [string]$EnvironmentConfig.AuthorityHost
    }
    $tenantSegment = if ([string]::IsNullOrWhiteSpace($TenantId)) { 'common' } else { $TenantId }
    $tokenUri = "$($authorityHost.TrimEnd('/'))/$tenantSegment/oauth2/v2.0/token"

    Invoke-RestMethod -Method POST -Uri $tokenUri -Body $Body -ContentType 'application/x-www-form-urlencoded' -ErrorAction Stop
}

function Send-InTUIBrowserAuthResponse {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Net.HttpListenerContext]$Context,

        [Parameter(Mandatory)]
        [string]$Html
    )

    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Html)
    $Context.Response.ContentType = 'text/html; charset=utf-8'
    $Context.Response.ContentLength64 = $bytes.Length
    $Context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $Context.Response.Close()
}

function Start-InTUIBrowserAuthRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Uri
    )

    Start-Process $Uri | Out-Null
}

function New-InTUIBrowserAuthAuthorizeUri {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$AuthorityHost,

        [Parameter(Mandatory)]
        [string]$TenantSegment,

        [Parameter(Mandatory)]
        [string]$ClientId,

        [Parameter(Mandatory)]
        [string]$RedirectUri,

        [Parameter(Mandatory)]
        [string[]]$Scopes,

        [Parameter(Mandatory)]
        [string]$State,

        [Parameter(Mandatory)]
        [string]$CodeChallenge,

        [Parameter()]
        [string]$Claims
    )

    $authParams = [ordered]@{
        client_id             = $ClientId
        response_type         = 'code'
        redirect_uri          = $RedirectUri
        response_mode         = 'query'
        scope                 = ($Scopes -join ' ')
        state                 = $State
        code_challenge        = $CodeChallenge
        code_challenge_method = 'S256'
        prompt                = 'select_account'
    }
    if (-not [string]::IsNullOrWhiteSpace($Claims)) {
        $authParams['claims'] = $Claims
    }

    $query = ($authParams.GetEnumerator() | ForEach-Object {
        "$($_.Key)=$([uri]::EscapeDataString([string]$_.Value))"
    }) -join '&'
    return "$($AuthorityHost.TrimEnd('/'))/$TenantSegment/oauth2/v2.0/authorize?$query"
}

function Get-InTUIBrowserAccessToken {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Scopes,

        [Parameter(Mandatory)]
        [hashtable]$EnvironmentConfig,

        [Parameter()]
        [string]$TenantId,

        [Parameter()]
        [string]$ClientId,

        [Parameter()]
        [string]$Claims,

        [Parameter()]
        [object]$Options
    )

    $resolvedClientId = if (-not [string]::IsNullOrWhiteSpace($ClientId)) {
        $ClientId
    }
    else {
        '14d82eec-204b-4c2f-b7e8-296a70dab67e'
    }

    $resolvedScopes = ConvertTo-InTUIBrowserAuthScope -Scopes $Scopes -EnvironmentConfig $EnvironmentConfig
    $successHtml = Resolve-InTUIBrowserAuthHtml -Type Success -Options $Options
    $errorHtml = Resolve-InTUIBrowserAuthHtml -Type Error -Options $Options
    $authorityHost = if ([string]::IsNullOrWhiteSpace([string]$EnvironmentConfig.AuthorityHost)) {
        'https://login.microsoftonline.com'
    }
    else {
        [string]$EnvironmentConfig.AuthorityHost
    }
    $tenantSegment = if ([string]::IsNullOrWhiteSpace($TenantId)) { 'common' } else { $TenantId }
    $redirectPort = Get-InTUIBrowserAuthFreePort
    $redirectUri = "http://localhost:$redirectPort/"
    $verifier = New-InTUIBrowserAuthCodeVerifier
    $challenge = New-InTUIBrowserAuthCodeChallenge -Verifier $verifier
    $state = [guid]::NewGuid().ToString('N')

    $authUri = New-InTUIBrowserAuthAuthorizeUri `
        -AuthorityHost $authorityHost `
        -TenantSegment $tenantSegment `
        -ClientId $resolvedClientId `
        -RedirectUri $redirectUri `
        -Scopes $resolvedScopes `
        -State $state `
        -CodeChallenge $challenge `
        -Claims $Claims

    $listener = [System.Net.HttpListener]::new()
    $listener.Prefixes.Add($redirectUri)
    $listener.Start()

    try {
        Start-InTUIBrowserAuthRequest -Uri $authUri

        $contextTask = $listener.GetContextAsync()
        if (-not $contextTask.Wait([timespan]::FromMinutes(5))) {
            throw 'Authentication timed out after 5 minutes.'
        }

        $context = $contextTask.Result
        $code = $context.Request.QueryString['code']
        $error = $context.Request.QueryString['error']
        $errorDescription = $context.Request.QueryString['error_description']
        $returnedState = $context.Request.QueryString['state']

        if ([string]::IsNullOrWhiteSpace($code)) {
            Send-InTUIBrowserAuthResponse -Context $context -Html $errorHtml
        }
        else {
            Send-InTUIBrowserAuthResponse -Context $context -Html $successHtml
        }

        if ($returnedState -ne $state) {
            throw 'OAuth state mismatch. Authentication was cancelled for safety.'
        }
        if ([string]::IsNullOrWhiteSpace($code)) {
            throw "Authorization failed: $error - $errorDescription"
        }

        $body = @{
            client_id     = $resolvedClientId
            grant_type    = 'authorization_code'
            code          = $code
            redirect_uri  = $redirectUri
            code_verifier = $verifier
            scope         = ($resolvedScopes -join ' ')
        }
        $tokens = Invoke-InTUIBrowserAuthTokenRequest -EnvironmentConfig $EnvironmentConfig -TenantId $TenantId -Body $body
        if ([string]::IsNullOrWhiteSpace([string]$tokens.access_token)) {
            throw 'Browser authentication did not return an access token.'
        }

        return [string]$tokens.access_token
    }
    finally {
        if ($listener.IsListening) {
            $listener.Stop()
        }
        $listener.Close()
    }
}

function Connect-InTUIBrowserGraph {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Scopes,

        [Parameter(Mandatory)]
        [hashtable]$EnvironmentConfig,

        [Parameter()]
        [string]$TenantId,

        [Parameter()]
        [string]$ClientId,

        [Parameter()]
        [object]$Options
    )

    $accessToken = Get-InTUIBrowserAccessToken -Scopes $Scopes -EnvironmentConfig $EnvironmentConfig -TenantId $TenantId -ClientId $ClientId -Options $Options
    if ([string]::IsNullOrWhiteSpace($accessToken)) {
        throw 'Browser authentication did not return an access token.'
    }

    Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null

    $secureToken = ConvertTo-SecureString -String $accessToken -AsPlainText -Force
    Connect-MgGraph -AccessToken $secureToken -NoWelcome:$true -Environment $EnvironmentConfig.MgEnvironment
}
