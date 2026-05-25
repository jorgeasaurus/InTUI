function Initialize-InTUIBrowserAuthHelper {
    [CmdletBinding()]
    param()

    if ($script:InTUIBrowserAuthHelperReady -and $script:InTUIBrowserAuthHelperType) {
        return $true
    }

    Initialize-InTUIBrowserAuthAssemblies | Out-Null

    $referencedAssemblies = @($script:InTUIBrowserAuthAssemblyPaths) + @(
        'netstandard',
        'System.Linq',
        'System.Threading.Tasks',
        'System.Collections'
    )

    $codeTemplate = @"
using System;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Identity.Client;

public class __TYPE_NAME__
{
    public static string GetAccessToken(string clientId, string[] scopes, string tenantId, string authorityHost, string successHtml, string errorHtml)
    {
        return GetAccessTokenWithClaims(clientId, scopes, null, tenantId, authorityHost, successHtml, errorHtml);
    }

    public static string GetAccessTokenWithClaims(string clientId, string[] scopes, string claims, string tenantId, string authorityHost, string successHtml, string errorHtml)
    {
        try
        {
            var task = Task.Run(async () => await GetAccessTokenAsync(clientId, scopes, claims, tenantId, authorityHost, successHtml, errorHtml));
            if (task.Wait(TimeSpan.FromSeconds(180)))
            {
                return task.Result;
            }
            throw new TimeoutException("Authentication timed out");
        }
        catch (AggregateException ae)
        {
            if (ae.InnerException != null) throw ae.InnerException;
            throw;
        }
    }

    private static async Task<string> GetAccessTokenAsync(string clientId, string[] scopes, string claims, string tenantId, string authorityHost, string successHtml, string errorHtml)
    {
        var builder = PublicClientApplicationBuilder.Create(clientId)
            .WithRedirectUri("http://localhost");

        if (!string.IsNullOrEmpty(tenantId))
        {
            var host = string.IsNullOrEmpty(authorityHost) ? "https://login.microsoftonline.com" : authorityHost.TrimEnd('/');
            builder = builder.WithAuthority(host + "/" + tenantId);
        }

        IPublicClientApplication publicClientApp = builder.Build();

        using (var cts = new CancellationTokenSource(TimeSpan.FromSeconds(180)))
        {
            var webViewOptions = new SystemWebViewOptions
            {
                HtmlMessageSuccess = successHtml,
                HtmlMessageError = errorHtml
            };

            var tokenBuilder = publicClientApp.AcquireTokenInteractive(scopes)
                .WithPrompt(Prompt.SelectAccount)
                .WithUseEmbeddedWebView(false)
                .WithSystemWebViewOptions(webViewOptions);

            if (!string.IsNullOrEmpty(claims))
            {
                tokenBuilder = tokenBuilder.WithClaims(claims);
            }

            var result = await tokenBuilder.ExecuteAsync(cts.Token).ConfigureAwait(false);
            return result.AccessToken;
        }
    }
}
"@

    $hashBytes = [System.Security.Cryptography.SHA256]::Create().ComputeHash([System.Text.Encoding]::UTF8.GetBytes($codeTemplate))
    $hash = -join ($hashBytes | ForEach-Object { $_.ToString('x2') })
    $typeName = "InTUIBrowserAuth_$($hash.Substring(0, 16))"
    $loadedType = Get-InTUIBrowserAuthHelperType -TypeName $typeName
    if ($loadedType) {
        $script:InTUIBrowserAuthHelperType = $loadedType
        $script:InTUIBrowserAuthHelperReady = $true
        return $true
    }

    $code = $codeTemplate.Replace('__TYPE_NAME__', $typeName)
    $compiledTypes = Add-Type -ReferencedAssemblies $referencedAssemblies -TypeDefinition $code -Language CSharp -ErrorAction Stop -IgnoreWarnings -PassThru 3>$null
    $script:InTUIBrowserAuthHelperType = @($compiledTypes | Where-Object { $_.Name -eq $typeName } | Select-Object -First 1)
    if (-not $script:InTUIBrowserAuthHelperType) {
        throw "Failed to compile browser auth helper type '$typeName'."
    }

    $script:InTUIBrowserAuthHelperReady = $true
    return $true
}

function Get-InTUIBrowserAuthHelperType {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$TypeName
    )

    foreach ($assembly in [System.AppDomain]::CurrentDomain.GetAssemblies()) {
        try {
            $type = $assembly.GetType($TypeName, $false)
            if ($type) {
                return $type
            }
        }
        catch {
            continue
        }
    }

    return $null
}

function Invoke-InTUIBrowserAuthHelper {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$MethodName,

        [Parameter(Mandatory)]
        [object[]]$Arguments
    )

    Initialize-InTUIBrowserAuthHelper | Out-Null

    $method = $script:InTUIBrowserAuthHelperType.GetMethod($MethodName)
    if (-not $method) {
        throw "Browser auth helper method '$MethodName' was not found."
    }

    try {
        return $method.Invoke($null, $Arguments)
    }
    catch [System.Reflection.TargetInvocationException] {
        if ($_.Exception.InnerException) {
            throw $_.Exception.InnerException
        }

        throw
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

    return @($Scopes | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object {
        $scope = [string]$_
        if ($scope -match '^https://') {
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

    Initialize-InTUIBrowserAuthHelper | Out-Null

    $resolvedClientId = if (-not [string]::IsNullOrWhiteSpace($ClientId)) {
        $ClientId
    }
    else {
        '14d82eec-204b-4c2f-b7e8-296a70dab67e'
    }

    $resolvedScopes = ConvertTo-InTUIBrowserAuthScope -Scopes $Scopes -EnvironmentConfig $EnvironmentConfig
    $resolvedSuccessHtml = Resolve-InTUIBrowserAuthHtml -Type Success -Options $Options
    $resolvedErrorHtml = Resolve-InTUIBrowserAuthHtml -Type Error -Options $Options
    $authorityHost = $EnvironmentConfig.AuthorityHost

    if ([string]::IsNullOrWhiteSpace($Claims)) {
        return Invoke-InTUIBrowserAuthHelper -MethodName 'GetAccessToken' -Arguments ([object[]]@(
            $resolvedClientId,
            [string[]]$resolvedScopes,
            $TenantId,
            $authorityHost,
            $resolvedSuccessHtml,
            $resolvedErrorHtml
        ))
    }

    return Invoke-InTUIBrowserAuthHelper -MethodName 'GetAccessTokenWithClaims' -Arguments ([object[]]@(
        $resolvedClientId,
        [string[]]$resolvedScopes,
        $Claims,
        $TenantId,
        $authorityHost,
        $resolvedSuccessHtml,
        $resolvedErrorHtml
    ))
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
