function Initialize-InTUIBrowserAuthAssemblies {
    [CmdletBinding()]
    param()

    if ($script:InTUIBrowserAuthAssembliesReady) {
        return $true
    }

    Import-Module Microsoft.Graph.Authentication -ErrorAction Stop

    $loadedAssemblies = [System.AppDomain]::CurrentDomain.GetAssemblies()
    $msalAssembly = $loadedAssemblies | Where-Object { $_.GetName().Name -eq 'Microsoft.Identity.Client' } | Select-Object -First 1
    $abstractionsAssembly = $loadedAssemblies | Where-Object { $_.GetName().Name -eq 'Microsoft.IdentityModel.Abstractions' } | Select-Object -First 1

    $module = Get-Module Microsoft.Graph.Authentication -ListAvailable | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $module) {
        throw 'Microsoft.Graph.Authentication module was not found.'
    }

    if (-not $msalAssembly) {
        $msalPath = Get-InTUIBrowserAuthDependencyPath -ModuleBase $module.ModuleBase -FileName 'Microsoft.Identity.Client.dll'
        if (-not $msalPath) {
            throw 'Microsoft.Identity.Client.dll was not found in Microsoft.Graph.Authentication.'
        }

        $msalAssembly = [System.Reflection.Assembly]::LoadFrom($msalPath)
    }

    if (-not $abstractionsAssembly) {
        $abstractionsPath = Get-InTUIBrowserAuthDependencyPath -ModuleBase $module.ModuleBase -FileName 'Microsoft.IdentityModel.Abstractions.dll'
        if ($abstractionsPath) {
            $abstractionsAssembly = [System.Reflection.Assembly]::LoadFrom($abstractionsPath)
        }
    }

    $script:InTUIBrowserAuthAssemblyPaths = @($msalAssembly.Location, $abstractionsAssembly.Location) |
        Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } |
        Select-Object -Unique
    Register-InTUIBrowserAuthAssemblyResolver -AssemblyPaths $script:InTUIBrowserAuthAssemblyPaths
    $script:InTUIBrowserAuthAssembliesReady = $true
    return $true
}

function Get-InTUIBrowserAuthDependencyPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ModuleBase,

        [Parameter(Mandatory)]
        [string]$FileName
    )

    $dependencyPaths = @(Get-ChildItem -Path $ModuleBase -Recurse -Filter $FileName -File -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty FullName)
    if ($dependencyPaths.Count -eq 0) {
        return $null
    }

    $preferredRuntime = if ($PSVersionTable.PSEdition -eq 'Core') { 'Core' } else { 'Desktop' }
    $preferredPath = $dependencyPaths |
        Where-Object { ($_.Replace('\', '/')) -match "/Dependencies/$preferredRuntime/" } |
        Select-Object -First 1
    if ($preferredPath) {
        return $preferredPath
    }

    return ($dependencyPaths | Select-Object -First 1)
}

function Register-InTUIBrowserAuthAssemblyResolver {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$AssemblyPaths
    )

    $resolverState = Get-InTUIBrowserAuthAssemblyResolverState

    foreach ($assemblyPath in @($AssemblyPaths)) {
        if ([string]::IsNullOrWhiteSpace($assemblyPath) -or -not (Test-Path $assemblyPath)) {
            continue
        }

        $assemblyName = [System.Reflection.AssemblyName]::GetAssemblyName($assemblyPath)
        $resolverState.AssemblyMap[$assemblyName.Name] = $assemblyPath
    }

    if ($resolverState.AssemblyMap.Count -eq 0) {
        return
    }

    if ($resolverState.Registered) {
        $script:InTUIBrowserAuthAssemblyResolverRegistered = $true
        return
    }

    # The embedded MSAL helper can request these dependencies after Add-Type compiles.
    # Keep the process-wide resolvers constrained to the Graph Authentication assemblies in this map.
    $resolverState.AppDomainResolver = [System.ResolveEventHandler]{
        param($Sender, $Args)

        $requestedName = [System.Reflection.AssemblyName]::new($Args.Name).Name
        return (Resolve-InTUIBrowserAuthAssembly -Name $requestedName)
    }
    [System.AppDomain]::CurrentDomain.add_AssemblyResolve($resolverState.AppDomainResolver)

    $resolverState.LoadContextResolver = [System.Func[
        System.Runtime.Loader.AssemblyLoadContext,
        System.Reflection.AssemblyName,
        System.Reflection.Assembly
    ]]{
        param($Context, $AssemblyName)

        return (Resolve-InTUIBrowserAuthAssembly -Name $AssemblyName.Name -LoadContext $Context)
    }
    [System.Runtime.Loader.AssemblyLoadContext]::Default.add_Resolving($resolverState.LoadContextResolver)

    $resolverState.Registered = $true
    $script:InTUIBrowserAuthAssemblyResolverRegistered = $true
}

function Get-InTUIBrowserAuthAssemblyResolverState {
    [CmdletBinding()]
    param()

    $stateKey = 'InTUI.BrowserAuth.AssemblyResolverState'
    $state = [System.AppDomain]::CurrentDomain.GetData($stateKey)
    if (-not $state) {
        $state = @{
            AssemblyMap         = @{}
            Registered          = $false
            AppDomainResolver   = $null
            LoadContextResolver = $null
        }
        [System.AppDomain]::CurrentDomain.SetData($stateKey, $state)
    }

    if (-not $state.AssemblyMap) {
        $state.AssemblyMap = @{}
    }

    return $state
}

function Resolve-InTUIBrowserAuthAssembly {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter()]
        [System.Runtime.Loader.AssemblyLoadContext]$LoadContext
    )

    $resolverState = Get-InTUIBrowserAuthAssemblyResolverState
    if (-not $resolverState.AssemblyMap -or -not $resolverState.AssemblyMap.ContainsKey($Name)) {
        return $null
    }

    $loadedAssembly = [System.AppDomain]::CurrentDomain.GetAssemblies() |
        Where-Object { $_.GetName().Name -eq $Name } |
        Select-Object -First 1
    if ($loadedAssembly) {
        return $loadedAssembly
    }

    $assemblyPath = $resolverState.AssemblyMap[$Name]
    if ($LoadContext) {
        return $LoadContext.LoadFromAssemblyPath($assemblyPath)
    }

    return [System.Reflection.Assembly]::LoadFrom($assemblyPath)
}
