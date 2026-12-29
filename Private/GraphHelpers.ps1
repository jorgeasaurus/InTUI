function Get-InTUIGraphConnectionDisplay {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Context,

        [Parameter()]
        [string]$ClientId,

        [Parameter()]
        [switch]$ClientCredential
    )

    $connectionType = if ($ClientCredential -or [string]$Context.AuthType -eq 'AppOnly') { 'Service Principal' } else { 'User' }
    $account = if ($connectionType -eq 'Service Principal') {
        $Context.AppName ?? $ClientId ?? 'Service Principal'
    }
    else {
        $Context.Account ?? 'Unknown'
    }

    return [pscustomobject]@{
        Account        = $account
        ConnectionType = $connectionType
    }
}

function Show-InTUIGraphScopes {
    [CmdletBinding()]
    param()

    if (-not $script:Connected) {
        Show-InTUIWarning "Not connected to Microsoft Graph."
        Read-InTUIKey
        return
    }

    $context = Get-MgContext -ErrorAction SilentlyContinue
    if (-not $context) {
        Show-InTUIWarning "No active Microsoft Graph context found."
        Read-InTUIKey
        return
    }

    $connectionDisplay = Get-InTUIGraphConnectionDisplay -Context $context
    $scopes = @($context.Scopes | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | Sort-Object -Unique)

    if ($scopes.Count -eq 0) {
        Show-InTUIWarning "The current Microsoft Graph context does not report any scopes."
        Read-InTUIKey
        return
    }

    $content = @(
        "[grey]Tenant:[/] $($context.TenantId ?? 'Unknown')"
        "[grey]Account:[/] $($connectionDisplay.Account)"
        "[grey]Auth:[/] $($connectionDisplay.ConnectionType)"
        ''
        "[grey]Scopes:[/]"
    )

    foreach ($scope in $scopes) {
        $content += "- $scope"
    }

    Show-InTUIPanel -Title "[blue]Current Graph Scopes[/]" -Content ($content -join "`n") -BorderColor Blue
    Read-InTUIKey
}

function Connect-InTUIGraph {
    <#
    .SYNOPSIS
        Connects to Microsoft Graph with required scopes for Intune management.
    .PARAMETER Scopes
        Graph API permission scopes to request for delegated auth.
    .PARAMETER TenantId
        Optional tenant ID or domain.
    .PARAMETER ClientId
        Application (client) ID for service principal auth.
    .PARAMETER ClientSecret
        Client secret for service principal auth.
    .PARAMETER Environment
        Cloud environment: Global, USGov, USGovDoD, or China.
    .PARAMETER UseBrowserAuth
        Use InTUI's WAM-free PKCE loopback browser flow for delegated auth.
    .PARAMETER BrowserSuccessContent
        Browser auth success page content.
    .PARAMETER BrowserErrorContent
        Browser auth error page content.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'Microsoft.Graph.Authentication requires a PSCredential for client secret authentication.')]
    [CmdletBinding()]
    param(
        [Parameter()]
        [string[]]$Scopes = @(
            'DeviceManagementManagedDevices.ReadWrite.All',
            'DeviceManagementManagedDevices.PrivilegedOperations.All',
            'DeviceManagementApps.ReadWrite.All',
            'User.Read.All',
            'Group.Read.All',
            'GroupMember.Read.All',
            'DeviceManagementConfiguration.Read.All',
            'DeviceManagementServiceConfig.Read.All',
            'Directory.Read.All',
            'AuditLog.Read.All',
            'BitlockerKey.ReadBasic.All',
            'BitlockerKey.Read.All'
        ),

        [Parameter()]
        [string]$TenantId,

        [Parameter()]
        [string]$ClientId,

        [Parameter()]
        [string]$ClientSecret,

        [Parameter()]
        [ValidateSet('Global', 'USGov', 'USGovDoD', 'China')]
        [string]$Environment = 'Global',

        [Parameter()]
        [switch]$UseDeviceCode,

        [Parameter()]
        [switch]$UseBrowserAuth,

        [Parameter()]
        [object]$BrowserSuccessContent,

        [Parameter()]
        [object]$BrowserErrorContent
    )

    $envConfig = $script:CloudEnvironments[$Environment]

    $useClientCredential = $ClientId -and $ClientSecret -and $TenantId

    try {
        $authMode = Resolve-InTUIGraphAuthMode -ClientCredential:$useClientCredential -UseDeviceCode:$UseDeviceCode -UseBrowserAuth:$UseBrowserAuth

        Write-InTUILog -Message "Connecting to Microsoft Graph" -Context @{
            Environment  = $Environment
            GraphBaseUrl = $envConfig.GraphBaseUrl
            TenantId     = $TenantId
            AuthMode     = $authMode
        }

        if ($authMode -eq 'ClientCredential') {
            $secureSecret = ConvertTo-SecureString -String $ClientSecret -AsPlainText -Force
            $credential = [System.Management.Automation.PSCredential]::new($ClientId, $secureSecret)
            Connect-MgGraph -TenantId $TenantId -ClientSecretCredential $credential -NoWelcome:$true -Environment $envConfig.MgEnvironment
        }
        else {
            if ($authMode -eq 'BrowserAuth') {
                Connect-InTUIBrowserGraph -Scopes $Scopes -EnvironmentConfig $envConfig -TenantId $TenantId -ClientId $ClientId -SuccessContent $BrowserSuccessContent -ErrorContent $BrowserErrorContent
            }
            else {
                $params = @{
                    Scopes       = $Scopes
                    ContextScope = 'Process'
                    NoWelcome    = $true
                    Environment  = $envConfig.MgEnvironment
                }
                if ($TenantId) { $params['TenantId'] = $TenantId }
                $params['UseDeviceCode'] = $true
                if ($ClientId) {
                    $params['ClientId'] = $ClientId
                }

                Connect-MgGraph @params
            }
        }

        $context = Get-MgContext
        if (-not $context) { return $false }

        $script:CloudEnvironment = $Environment
        $script:GraphBaseUrl = $envConfig.GraphBaseUrl
        $script:GraphBetaUrl = $envConfig.GraphBetaUrl
        $script:Connected = $true
        Set-InTUIGraphAuthModeState -AuthMode $authMode
        $script:TenantId = $context.TenantId
        $connectionDisplay = Get-InTUIGraphConnectionDisplay -Context $context -ClientId $ClientId -ClientCredential:$useClientCredential
        $script:Account = $connectionDisplay.Account
        $script:ConnectedClientId = $context.ClientId
        $script:ConnectionType = $connectionDisplay.ConnectionType
        Write-InTUILog -Message "Connected to Microsoft Graph" -Context @{
            TenantId       = $context.TenantId
            Account        = $script:Account
            ConnectionType = $script:ConnectionType
            Environment    = $Environment
        }
        return $true
    }
    catch {
        Write-InTUILog -Level 'ERROR' -Message "Failed to connect to Microsoft Graph: $($_.Exception.Message)"
        Write-InTUIText "[red]Failed to connect to Microsoft Graph: $(ConvertTo-InTUISafeMarkup -Text $_.Exception.Message)[/]"
        return $false
    }
}

function Reconnect-InTUIGraph {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Reconnect is the established internal verb for refreshing the active Graph session.')]
    [CmdletBinding()]
    param(
        [Parameter()]
        [string[]]$Scopes,

        [Parameter()]
        [string]$TenantId,

        [Parameter()]
        [ValidateSet('Global', 'USGov', 'USGovDoD', 'China')]
        [string]$Environment,

        [Parameter()]
        [switch]$UseDeviceCode,

        [Parameter()]
        [switch]$UseBrowserAuth,

        [Parameter()]
        [object]$BrowserSuccessContent,

        [Parameter()]
        [object]$BrowserErrorContent
    )

    $context = Get-MgContext -ErrorAction SilentlyContinue
    $currentScopes = if ($context) {
        @($context.Scopes | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | Sort-Object -Unique)
    }
    else {
        @()
    }

    if (-not $PSBoundParameters.ContainsKey('TenantId') -and -not [string]::IsNullOrWhiteSpace([string]$script:TenantId)) {
        $TenantId = $script:TenantId
    }

    if (-not $PSBoundParameters.ContainsKey('Environment')) {
        $Environment = if ([string]::IsNullOrWhiteSpace([string]$script:CloudEnvironment)) { 'Global' } else { $script:CloudEnvironment }
    }

    if (-not $PSBoundParameters.ContainsKey('Scopes')) {
        $Scopes = $currentScopes
    }

    $scopeList = @($Scopes)

    $delegatedAuthMode = if ($PSBoundParameters.ContainsKey('UseDeviceCode') -or $PSBoundParameters.ContainsKey('UseBrowserAuth')) {
        Resolve-InTUIGraphDelegatedAuthMode -UseDeviceCode:$UseDeviceCode -UseBrowserAuth:$UseBrowserAuth
    }
    else {
        Get-InTUIGraphCurrentDelegatedAuthMode
    }

    Write-InTUILog -Message 'Reconnecting to Microsoft Graph' -Context @{
        TenantId      = $TenantId
        Environment   = $Environment
        ScopeCount    = $scopeList.Count
        AuthMode      = $delegatedAuthMode
    }

    $connectParams = @{ Environment = $Environment }
    if (-not [string]::IsNullOrWhiteSpace($TenantId)) {
        $connectParams['TenantId'] = $TenantId
    }
    if ($scopeList.Count -gt 0) {
        $connectParams['Scopes'] = $scopeList
    }
    Add-InTUIGraphDelegatedAuthParameters `
        -Parameters $connectParams `
        -AuthMode $delegatedAuthMode `
        -BrowserSuccessContent $BrowserSuccessContent `
        -BrowserErrorContent $BrowserErrorContent

    if ($delegatedAuthMode -ne 'BrowserAuth') {
        $null = Disconnect-MgGraph -ErrorAction SilentlyContinue
        $script:Connected = $false
    }

    return (Connect-InTUIGraph @connectParams)
}

function Get-InTUIGraphErrorRawDetails {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )

    $rawDetails = $ErrorRecord.ErrorDetails.Message
    if (-not [string]::IsNullOrWhiteSpace($rawDetails)) {
        return $rawDetails
    }

    $responseContent = $ErrorRecord.Exception.Response?.Content
    if ($null -eq $responseContent) {
        return $null
    }

    try {
        return $responseContent.ReadAsStringAsync().GetAwaiter().GetResult()
    }
    catch {
        return $null
    }
}

function Get-InTUIIntuneNestedErrorMessage {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$Text
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $null
    }

    $nestedCodeMatch = [regex]::Match($Text, '(?:\\"|")ErrorCode(?:\\"|")\s*:\s*(?:\\"|")(?<code>[^"\\]+)')
    $activityIdMatch = [regex]::Match($Text, 'Activity ID:\s*(?<activityId>[0-9a-fA-F-]{36})')
    if (-not $nestedCodeMatch.Success -or -not $activityIdMatch.Success) {
        return $null
    }

    return "$($nestedCodeMatch.Groups['code'].Value): Intune service rejected the request. Activity ID: $($activityIdMatch.Groups['activityId'].Value)"
}

function ConvertFrom-InTUIGraphErrorJson {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$RawDetails
    )

    if ([string]::IsNullOrWhiteSpace($RawDetails)) {
        return $null
    }

    try {
        $errorDetail = $RawDetails | ConvertFrom-Json
    }
    catch {
        return $null
    }

    $intuneMessage = Get-InTUIIntuneNestedErrorMessage -Text $RawDetails
    if ($intuneMessage) {
        return $intuneMessage
    }

    if ($errorDetail.error) {
        $code = [string]$errorDetail.error.code
        $message = [string]$errorDetail.error.message
        if ([string]::IsNullOrWhiteSpace($code)) {
            return $message
        }

        return "$code`: $message"
    }

    if ($errorDetail.message) {
        return [string]$errorDetail.message
    }

    return $RawDetails
}

function Get-InTUIGraphErrorMessage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )

    $errorMessage = $ErrorRecord.Exception.Message
    $rawDetails = Get-InTUIGraphErrorRawDetails -ErrorRecord $ErrorRecord
    $errorText = $rawDetails

    if ([string]::IsNullOrWhiteSpace($errorText) -and $errorMessage -match '\{"error"') {
        $jsonStart = $errorMessage.IndexOf('{"error"')
        if ($jsonStart -ge 0) {
            $rawDetails = $errorMessage.Substring($jsonStart)
            $errorText = $rawDetails
        }
    }

    $parsedErrorMessage = (ConvertFrom-InTUIGraphErrorJson -RawDetails $errorText) ??
        (Get-InTUIIntuneNestedErrorMessage -Text $errorText) ??
        (Get-InTUIIntuneNestedErrorMessage -Text $errorMessage)

    if ($parsedErrorMessage) {
        $errorMessage = $parsedErrorMessage
    }

    if ([string]::IsNullOrWhiteSpace($errorMessage)) {
        $errorMessage = "Request failed (HTTP $($ErrorRecord.Exception.Response.StatusCode))"
        if ($ErrorRecord.Exception.Response.ReasonPhrase) {
            $errorMessage += " - $($ErrorRecord.Exception.Response.ReasonPhrase)"
        }
    }

    return [pscustomobject]@{
        Message = $errorMessage
        RawBody = $rawDetails
    }
}

function Get-InTUIGraphRetryStatusCode {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )

    $rawStatus = $ErrorRecord.Exception.Response?.StatusCode
    if ($null -eq $rawStatus) {
        $rawStatus = $ErrorRecord.Exception.PSObject.Properties['StatusCode']?.Value
    }
    if ($null -eq $rawStatus) {
        return $null
    }

    if ($rawStatus -is [int]) {
        return $rawStatus
    }
    if ($rawStatus -is [System.Net.HttpStatusCode]) {
        return [int]$rawStatus
    }

    $parsedInt = 0
    if ([int]::TryParse([string]$rawStatus, [ref]$parsedInt)) {
        return $parsedInt
    }

    $parsedEnum = [System.Net.HttpStatusCode]::OK
    if ([System.Enum]::TryParse([System.Net.HttpStatusCode], [string]$rawStatus, $true, [ref]$parsedEnum)) {
        return [int]$parsedEnum
    }

    return $null
}

function Get-InTUIGraphRetryDelaySeconds {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)]
        [System.Management.Automation.ErrorRecord]$ErrorRecord,

        [Parameter(Mandatory)]
        [int]$Attempt,

        [Parameter()]
        [int]$BaseDelaySeconds = 2,

        [Parameter()]
        [int]$MaxDelaySeconds = 60
    )

    $headers = $ErrorRecord.Exception.Response?.Headers
    if ($null -ne $headers) {
        $retryAfterProp = $headers.PSObject.Properties['RetryAfter']?.Value
        if ($null -ne $retryAfterProp) {
            if ($null -ne $retryAfterProp.Delta) {
                $deltaSeconds = [int][math]::Ceiling($retryAfterProp.Delta.TotalSeconds)
                return [math]::Max(1, [math]::Min($MaxDelaySeconds, $deltaSeconds))
            }
            if ($null -ne $retryAfterProp.Date) {
                $dateSeconds = [int][math]::Ceiling(($retryAfterProp.Date - [DateTimeOffset]::UtcNow).TotalSeconds)
                return [math]::Max(1, [math]::Min($MaxDelaySeconds, $dateSeconds))
            }
        }

        $headerValue = $null
        if ($headers -is [System.Collections.IDictionary]) {
            foreach ($key in $headers.Keys) {
                if ([string]$key -ieq 'Retry-After') {
                    $headerValue = $headers[$key]
                    break
                }
            }
        }
        elseif ($headers -is [System.Net.Http.Headers.HttpHeaders]) {
            $values = $null
            if ($headers.TryGetValues('Retry-After', [ref]$values)) {
                $headerValue = @($values)[0]
            }
        }
        else {
            try {
                $headerValue = $headers['Retry-After']
            }
            catch {
                $null = $_
            }
        }

        if (-not [string]::IsNullOrWhiteSpace([string]$headerValue)) {
            $parsedSeconds = 0
            if ([int]::TryParse(([string]$headerValue).Trim(), [ref]$parsedSeconds)) {
                return [math]::Max(1, [math]::Min($MaxDelaySeconds, $parsedSeconds))
            }

            $parsedDate = [DateTimeOffset]::MinValue
            if ([DateTimeOffset]::TryParse(([string]$headerValue).Trim(), [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$parsedDate)) {
                $dateSeconds = [int][math]::Ceiling(($parsedDate - [DateTimeOffset]::UtcNow).TotalSeconds)
                return [math]::Max(1, [math]::Min($MaxDelaySeconds, $dateSeconds))
            }
        }
    }

    $backoffSeconds = [int]($BaseDelaySeconds * [math]::Pow(2, [math]::Max(0, $Attempt - 1)))
    return [math]::Max(1, [math]::Min($MaxDelaySeconds, $backoffSeconds))
}

function Wait-InTUIRetryDelay {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [int]$Seconds
    )

    if ($Seconds -gt 0) {
        Start-Sleep -Seconds $Seconds
    }
}

function Invoke-InTUIGraphRequestWithRetry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$RequestParams,

        [Parameter()]
        [int]$MaxRetries = 3,

        [Parameter()]
        [int]$BaseDelaySeconds = 2,

        [Parameter()]
        [int]$MaxRetryDelaySeconds = 60
    )

    if (Get-Command -Name 'Update-InTUIBrowserGraphTokenIfNeeded' -ErrorAction SilentlyContinue) {
        $null = Update-InTUIBrowserGraphTokenIfNeeded
    }

    $attempt = 0
    $refreshedAfterUnauthorized = $false

    while ($true) {
        try {
            return (Invoke-MgGraphRequest @RequestParams)
        }
        catch {
            $statusCode = Get-InTUIGraphRetryStatusCode -ErrorRecord $_

            if ($statusCode -eq 401 -and -not $refreshedAfterUnauthorized -and (Get-Command -Name 'Update-InTUIBrowserGraphTokenIfNeeded' -ErrorAction SilentlyContinue)) {
                $refreshedAfterUnauthorized = $true
                if (Update-InTUIBrowserGraphTokenIfNeeded -Force) {
                    continue
                }
            }

            $method = if ($RequestParams.Method) { [string]$RequestParams.Method } else { 'GET' }
            $requestUri = [string]$RequestParams.Uri
            $isIdempotentRead = ($method -eq 'GET') -or ($method -eq 'POST' -and $requestUri -match '/deviceManagement/reports/')
            $canRetryTransient = ($statusCode -eq 429) -or ($statusCode -in @(503, 504) -and $isIdempotentRead)

            if ($canRetryTransient -and $attempt -lt $MaxRetries) {
                $attempt++
                $delaySeconds = Get-InTUIGraphRetryDelaySeconds `
                    -ErrorRecord $_ `
                    -Attempt $attempt `
                    -BaseDelaySeconds $BaseDelaySeconds `
                    -MaxDelaySeconds $MaxRetryDelaySeconds

                Write-InTUILog -Level 'WARN' -Message "Graph API HTTP $statusCode; retrying in ${delaySeconds}s (attempt $attempt of $MaxRetries)" -Context @{
                    Uri          = $RequestParams.Uri
                    Method       = $method
                    StatusCode   = $statusCode
                    DelaySeconds = $delaySeconds
                    Attempt      = $attempt
                }

                Wait-InTUIRetryDelay -Seconds $delaySeconds
                continue
            }

            throw
        }
    }
}

function Invoke-InTUIGraphRequest {
    <#
    .SYNOPSIS
        Wrapper around Invoke-MgGraphRequest with error handling, transient retry, and pagination support.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Uri,

        [Parameter()]
        [ValidateSet('GET', 'POST', 'PATCH', 'DELETE')]
        [string]$Method = 'GET',

        [Parameter()]
        [hashtable]$Body,

        [Parameter()]
        [switch]$Beta,

        [Parameter()]
        [switch]$All,

        [Parameter()]
        [int]$Top = 0,

        [Parameter()]
        [hashtable]$Headers,

        [Parameter()]
        [ValidateRange(1, 10000)]
        [int]$MaxPages = 500,

        [Parameter()]
        [switch]$NoCache,

        [Parameter()]
        [switch]$SuppressErrorOutput
    )

    if (-not $script:Connected) {
        Write-InTUILog -Level 'WARN' -Message "Graph request attempted while not connected" -Context @{ Uri = $Uri }
        Write-InTUIText "[red]Not connected to Microsoft Graph. Run Connect-InTUI first.[/]"
        return $null
    }

    $baseUrl = if ($Beta) { $script:GraphBetaUrl } else { $script:GraphBaseUrl }

    if ($Uri -notmatch '^https://') {
        $fullUri = "$baseUrl/$($Uri.TrimStart('/'))"
    }
    else {
        $fullUri = $Uri
    }

    if ($Top -gt 0 -and $Method -eq 'GET') {
        $separator = if ($fullUri -match '\?') { '&' } else { '?' }
        $fullUri = "$fullUri$separator`$top=$Top"
    }

    # Check cache for GET requests
    if ($Method -eq 'GET' -and $script:CacheEnabled -and -not $NoCache) {
        $cached = Get-InTUICachedResponse -Uri $fullUri -Method $Method -Beta:$Beta -All:$All
        if ($null -ne $cached) {
            return $cached
        }
    }

    Write-InTUILog -Message "Graph API request" -Context @{
        Method = $Method
        Uri = $fullUri
        Beta = [bool]$Beta
        All = [bool]$All
        Environment = $script:CloudEnvironment
    }

    $params = @{
        Uri    = $fullUri
        Method = $Method
        OutputType = 'PSObject'
    }

    if ($Headers) {
        $params['Headers'] = $Headers
    }

    if ($Body) {
        $params['Body'] = $Body | ConvertTo-Json -Depth 10
        $params['ContentType'] = 'application/json'
    }

    try {
        $script:LastGraphError = $null
        $response = Invoke-InTUIGraphRequestWithRetry -RequestParams $params

        if ($All -and $Method -eq 'GET') {
            $allResults = [System.Collections.Generic.List[object]]::new()
            if ($response.value) {
                $allResults.AddRange(@($response.value))
            }

            $pageCount = 1
            while ($response.'@odata.nextLink') {
                $pageCount++
                if ($pageCount -gt $MaxPages) {
                    throw "Graph pagination exceeded max page limit of $MaxPages for '$fullUri'."
                }

                Write-InTUILog -Message "Fetching pagination page $pageCount" -Context @{ NextLink = $response.'@odata.nextLink' }
                $pageParams = @{ Uri = $response.'@odata.nextLink'; Method = 'GET'; OutputType = 'PSObject' }
                if ($Headers) { $pageParams['Headers'] = $Headers }
                $response = Invoke-InTUIGraphRequestWithRetry -RequestParams $pageParams
                if ($response.value) {
                    $allResults.AddRange(@($response.value))
                }
            }

            Write-InTUILog -Message "Graph API request completed" -Context @{ TotalResults = $allResults.Count; Pages = $pageCount }

            # Cache the paginated results
            if ($script:CacheEnabled -and -not $NoCache) {
                Set-InTUICachedResponse -Uri $fullUri -Data $allResults -Method $Method -Beta:$Beta -All
            }

            return $allResults
        }

        $resultCount = if ($response.value) { @($response.value).Count } else { 1 }
        Write-InTUILog -Message "Graph API request completed" -Context @{ ResultCount = $resultCount }

        # Cache single-page response
        if ($Method -eq 'GET' -and $script:CacheEnabled -and -not $NoCache) {
            Set-InTUICachedResponse -Uri $fullUri -Data $response -Method $Method -Beta:$Beta
        }

        # A write makes cached reads stale. Report queries use POST but change nothing.
        if ($Method -ne 'GET' -and $fullUri -notmatch '/deviceManagement/reports/') {
            $null = Clear-InTUICache
        }

        # Return $true for no-content success (e.g., 204) so $null exclusively means error
        return ($response ?? $true)
    }
    catch {
        $graphError = Get-InTUIGraphErrorMessage -ErrorRecord $_
        $errorMessage = $graphError.Message
        Write-InTUILog -Level 'ERROR' -Message "Graph API Error: $errorMessage" -Context @{ Uri = $fullUri; Method = $Method }
        $script:LastGraphError = [pscustomobject]@{
            Message    = $errorMessage
            Uri        = $fullUri
            Method     = $Method
            StatusCode = $_.Exception.Response.StatusCode
            RawBody    = $graphError.RawBody
        }
        if (-not $SuppressErrorOutput) {
            Write-InTUIText "[red]Graph API Error: $(ConvertTo-InTUISafeMarkup -Text $errorMessage)[/]"
        }
        return $null
    }
}

function Get-InTUIPagedResults {
    <#
    .SYNOPSIS
        Gets paged results from Graph API with navigation support.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Uri,

        [Parameter()]
        [switch]$Beta,

        [Parameter()]
        [int]$PageSize = $script:PageSize,

        [Parameter()]
        [string]$Filter,

        [Parameter()]
        [string]$Search,

        [Parameter()]
        [string]$Select,

        [Parameter()]
        [string]$OrderBy,

        [Parameter()]
        [string]$Expand,

        [Parameter()]
        [hashtable]$Headers,

        [Parameter()]
        [switch]$IncludeCount,

        [Parameter()]
        [switch]$NoCache,

        [Parameter()]
        [string]$NextLink
    )

    if (-not [string]::IsNullOrWhiteSpace($NextLink)) {
        $fullUri = $NextLink
    }
    else {
        $queryParams = @()

        if ($PageSize -gt 0) {
            $queryParams += "`$top=$PageSize"
        }
        if ($Filter) {
            $queryParams += "`$filter=$Filter"
        }
        if ($Search) {
            $searchValue = if ($Search.StartsWith('"')) { $Search } else { "`"$Search`"" }
            $queryParams += "`$search=$searchValue"
        }
        if ($Select) {
            $queryParams += "`$select=$Select"
        }
        if ($OrderBy) {
            $queryParams += "`$orderby=$OrderBy"
        }
        if ($Expand) {
            $queryParams += "`$expand=$Expand"
        }
        if ($IncludeCount) {
            $queryParams += "`$count=true"
        }

        $fullUri = $Uri
        if ($queryParams.Count -gt 0) {
            $fullUri = "$Uri`?$($queryParams -join '&')"
        }
    }

    $params = @{ Uri = $fullUri }
    if ($Beta) { $params['Beta'] = $true }
    if ($Headers) { $params['Headers'] = $Headers }
    if ($NoCache) { $params['NoCache'] = $true }

    $response = Invoke-InTUIGraphRequest @params

    # Guard: null or non-object response (e.g. $true from 204 No Content)
    if ($null -eq $response -or $response -is [bool]) {
        return @{ Results = @(); NextLink = $null; TotalCount = 0 }
    }

    $results = if ($response.value) { @($response.value) }
               elseif ($response -is [array]) { $response }
               else { @() }

    $resultCount = @($results).Count
    $odataCount = $response.'@odata.count'
    # Use @odata.count only when present and sensible (>= page results); otherwise use actual count
    $totalCount = if ($null -ne $odataCount -and $odataCount -ge $resultCount) { $odataCount } else { $resultCount }

    return @{
        Results    = $results
        NextLink   = $response.'@odata.nextLink'
        TotalCount = $totalCount
    }
}

function ConvertTo-InTUIUriQueryValue {
    <#
    .SYNOPSIS
        Percent-encodes the characters that would otherwise end or alter a query option.
    #>
    param([string]$Value)

    if ([string]::IsNullOrEmpty($Value)) { return $Value }
    return $Value.Replace('%', '%25').Replace('&', '%26').Replace('#', '%23').Replace('+', '%2B')
}

function ConvertTo-InTUISafeFilterValue {
    <#
    .SYNOPSIS
        Escapes a string for safe use inside an OData $filter expression in a request URI.
    #>
    param([string]$Value)

    if ([string]::IsNullOrEmpty($Value)) { return $Value }
    return ConvertTo-InTUIUriQueryValue -Value ($Value -replace "'", "''")
}

function ConvertTo-InTUISafeSearchValue {
    <#
    .SYNOPSIS
        Escapes a string for safe use inside a double-quoted $search clause in a request URI.
    #>
    param([string]$Value)

    if ([string]::IsNullOrEmpty($Value)) { return $Value }
    return ConvertTo-InTUIUriQueryValue -Value ($Value.Replace('\', '\\').Replace('"', '\"'))
}

function ConvertTo-InTUIUtcDateTime {
    <#
    .SYNOPSIS
        Converts a Graph timestamp to a UTC DateTime, whatever the local culture or time zone.
    .DESCRIPTION
        ConvertFrom-Json turns ISO timestamps into DateTime objects. Casting those to string and
        parsing them again drops the UTC marker and swaps day and month in many cultures.
    #>
    [CmdletBinding()]
    [OutputType([DateTime])]
    param(
        [Parameter(Mandatory)]
        [object]$Value
    )

    if ($Value -is [DateTimeOffset]) { return $Value.UtcDateTime }
    if ($Value -is [DateTime]) {
        if ($Value.Kind -eq [DateTimeKind]::Unspecified) {
            return [DateTime]::SpecifyKind($Value, [DateTimeKind]::Utc)
        }
        return $Value.ToUniversalTime()
    }

    $styles = [System.Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal'
    return [DateTime]::Parse([string]$Value, [cultureinfo]::InvariantCulture, $styles)
}

function Format-InTUIErrorCode {
    <#
    .SYNOPSIS
        Formats a signed or unsigned 32-bit error code as 0xXXXXXXXX.
    #>
    param([object]$ErrorCode)

    return '0x{0:X8}' -f ([int64]$ErrorCode -band 0xFFFFFFFFL)
}

function Format-InTUIDate {
    <#
    .SYNOPSIS
        Formats a Graph timestamp for display. Absolute dates are in UTC.
    #>
    param([object]$DateString)

    if ([string]::IsNullOrEmpty([string]$DateString)) { return 'N/A' }

    try {
        $date = ConvertTo-InTUIUtcDateTime -Value $DateString
        $diff = [DateTime]::UtcNow - $date

        # Expiry dates lie ahead; a few minutes ahead is only clock skew
        if ($diff.TotalMinutes -le -5) {
            return $date.ToString('yyyy-MM-dd HH:mm', [cultureinfo]::InvariantCulture)
        }
        elseif ($diff.TotalMinutes -lt 1) {
            return '0m ago'
        }
        elseif ($diff.TotalMinutes -lt 60) {
            return "$([math]::Floor($diff.TotalMinutes))m ago"
        }
        elseif ($diff.TotalHours -lt 24) {
            return "$([math]::Floor($diff.TotalHours))h ago"
        }
        elseif ($diff.TotalDays -lt 7) {
            return "$([math]::Floor($diff.TotalDays))d ago"
        }
        else {
            return $date.ToString('yyyy-MM-dd HH:mm', [cultureinfo]::InvariantCulture)
        }
    }
    catch {
        return [string]$DateString
    }
}

function Get-InTUIComplianceColor {
    <#
    .SYNOPSIS
        Returns markup color name based on compliance state.
    #>
    param([string]$State)

    switch ($State) {
        'compliant'     { return 'green' }
        'noncompliant'  { return 'red' }
        'error'         { return 'red' }
        'inGracePeriod' { return 'yellow' }
        'configManager' { return 'blue' }
        'conflict'      { return 'orange1' }
        default         { return 'grey' }
    }
}

function Get-InTUIInstallStateColor {
    <#
    .SYNOPSIS
        Returns markup color name based on app install state.
    #>
    param([string]$State)

    switch ($State) {
        'installed'       { return 'green' }
        'failed'          { return 'red' }
        'uninstallFailed' { return 'red' }
        'notInstalled'    { return 'grey' }
        'notApplicable'   { return 'grey' }
        default           { return 'yellow' }
    }
}

function Get-InTUIDeviceIcon {
    <#
    .SYNOPSIS
        Returns an icon character based on OS type.
    #>
    param([string]$OperatingSystem)

    switch -Wildcard ($OperatingSystem) {
        '*Windows*' { return '[blue]W[/]' }
        '*iOS*'     { return '[grey]i[/]' }
        '*iPadOS*'  { return '[grey]P[/]' }
        '*macOS*'   { return '[grey]m[/]' }
        '*Android*' { return '[green]A[/]' }
        '*Linux*'   { return '[yellow]L[/]' }
        default     { return '[grey]-[/]' }
    }
}

function Get-InTUIAppTypeIcon {
    <#
    .SYNOPSIS
        Returns an icon based on application type.
    #>
    param([string]$AppType)

    switch -Wildcard ($AppType) {
        '*win32*'           { return '[blue]W[/]' }
        '*msi*'             { return '[blue]M[/]' }
        '*ios*'             { return '[grey]i[/]' }
        '*android*'         { return '[green]A[/]' }
        '*webApp*'          { return '[cyan]w[/]' }
        '*office*'          { return '[orange1]O[/]' }
        '*microsoft*'       { return '[blue]M[/]' }
        '*store*'           { return '[cyan]S[/]' }
        '*managed*'         { return '[yellow]m[/]' }
        default             { return '[grey]-[/]' }
    }
}

function Get-InTUIPolicyIcon {
    <#
    .SYNOPSIS
        Returns an icon based on policy type.
    #>
    param([string]$PolicyType)

    switch -Wildcard ($PolicyType) {
        '*compliance*'      { return '[green]+[/]' }
        '*configuration*'   { return '[blue]*[/]' }
        '*conditional*'     { return '[yellow]![/]' }
        '*security*'        { return '[red]#[/]' }
        '*update*'          { return '[cyan]~[/]' }
        default             { return '[grey]-[/]' }
    }
}

function Get-InTUISecurityIcon {
    <#
    .SYNOPSIS
        Returns security-related icons.
    #>
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Shield', 'Lock', 'Unlock', 'Key', 'Warning', 'Error', 'Check', 'Cross')]
        [string]$Type
    )

    switch ($Type) {
        'Shield'  { return '[blue]#[/]' }
        'Lock'    { return '[green]#[/]' }
        'Unlock'  { return '[yellow]-[/]' }
        'Key'     { return '[yellow]k[/]' }
        'Warning' { return '[yellow]![/]' }
        'Error'   { return '[red]x[/]' }
        'Check'   { return '[green]+[/]' }
        'Cross'   { return '[red]x[/]' }
    }
}
