function Show-InTUIAssignmentConflictView {
    <#
    .SYNOPSIS
        Detects groups targeted by multiple configuration or compliance policies (potential conflicts).
    #>
    [CmdletBinding()]
    param()

    $exitView = $false

    while (-not $exitView) {
        Clear-Host
        Show-InTUIHeader
        Show-InTUIBreadcrumb -Path @('Home', 'Assignment Conflicts')

        $choices = @('Configuration Profiles', 'Compliance Policies', '─────────────', 'Back to Home')
        $selection = Show-InTUIMenu -Title "[yellow]Assignment Conflict Check[/]" -Choices $choices

        switch ($selection) {
            'Configuration Profiles' {
                Show-InTUIConfigConflicts
            }
            'Compliance Policies' {
                Show-InTUIComplianceConflicts
            }
            'Back to Home' {
                $exitView = $true
            }
            default { continue }
        }
    }
}

function Show-InTUIConfigConflicts {
    <#
    .SYNOPSIS
        Finds groups targeted by multiple configuration profiles.
    #>
    [CmdletBinding()]
    param()

    Clear-Host
    Show-InTUIHeader
    Show-InTUIBreadcrumb -Path @('Home', 'Assignment Conflicts', 'Configuration Profiles')

    $data = Show-InTUILoading -Title "[yellow]Loading configuration profiles...[/]" -ScriptBlock {
        $catalog = Invoke-InTUIGraphRequest -Uri '/deviceManagement/configurationPolicies?$expand=assignments&$top=100' -Beta -All
        $legacy = Invoke-InTUIGraphRequest -Uri '/deviceManagement/deviceConfigurations?$expand=assignments&$top=100' -Beta -All
        @{
            Catalog = $catalog
            Legacy  = $legacy
        }
    }

    $allPolicies = @()
    foreach ($source in @($data.Catalog, $data.Legacy)) {
        $items = @($source | Where-Object { $_ })
        foreach ($policy in $items) {
            $allPolicies += $policy
        }
    }

    $conflicts = @(Find-InTUIAssignmentOverlaps -Policies $allPolicies)

    if ($conflicts.Count -eq 0) {
        Show-InTUISuccess "No assignment conflicts detected among $($allPolicies.Count) configuration profiles."
        Read-InTUIKey
        return
    }

    $rows = @()
    foreach ($conflict in $conflicts) {
        $rows += , @(
            (ConvertTo-InTUISafeMarkup -Text $conflict.GroupName),
            (ConvertTo-InTUISafeMarkup -Text $conflict.PolicyA),
            (ConvertTo-InTUISafeMarkup -Text $conflict.PolicyB),
            ($conflict.Platform ?? 'N/A')
        )
    }

    Show-InTUIWarning "Found $($conflicts.Count) potential conflict(s)."
    Write-InTUIText ""

    Render-InTUITable -Title "Configuration Profile Conflicts" -Columns @('Group', 'Policy A', 'Policy B', 'Platform') -Rows $rows -BorderColor Yellow

    Read-InTUIKey
}

function Show-InTUIComplianceConflicts {
    <#
    .SYNOPSIS
        Finds groups targeted by multiple compliance policies.
    #>
    [CmdletBinding()]
    param()

    Clear-Host
    Show-InTUIHeader
    Show-InTUIBreadcrumb -Path @('Home', 'Assignment Conflicts', 'Compliance Policies')

    $data = Show-InTUILoading -Title "[yellow]Loading compliance policies...[/]" -ScriptBlock {
        Invoke-InTUIGraphRequest -Uri '/deviceManagement/deviceCompliancePolicies?$expand=assignments&$top=100' -Beta -All
    }

    $allPolicies = @($data | Where-Object { $_ })

    $conflicts = @(Find-InTUIAssignmentOverlaps -Policies $allPolicies)

    if ($conflicts.Count -eq 0) {
        Show-InTUISuccess "No assignment conflicts detected among $($allPolicies.Count) compliance policies."
        Read-InTUIKey
        return
    }

    $rows = @()
    foreach ($conflict in $conflicts) {
        $rows += , @(
            (ConvertTo-InTUISafeMarkup -Text $conflict.GroupName),
            (ConvertTo-InTUISafeMarkup -Text $conflict.PolicyA),
            (ConvertTo-InTUISafeMarkup -Text $conflict.PolicyB),
            ($conflict.Platform ?? 'N/A')
        )
    }

    Show-InTUIWarning "Found $($conflicts.Count) potential conflict(s)."
    Write-InTUIText ""

    Render-InTUITable -Title "Compliance Policy Conflicts" -Columns @('Group', 'Policy A', 'Policy B', 'Platform') -Rows $rows -BorderColor Yellow

    Read-InTUIKey
}

function Resolve-InTUIPolicyPlatforms {
    <#
    .SYNOPSIS
        Normalizes a policy's target platform(s) from Settings Catalog `platforms`, `Platform`, or `@odata.type`.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [object]$Policy
    )

    $rawTokens = [System.Collections.Generic.List[string]]::new()

    $platformsProp = $Policy.PSObject.Properties['platforms']?.Value
    if (-not [string]::IsNullOrWhiteSpace([string]$platformsProp)) {
        foreach ($token in ([string]$platformsProp -split ',')) {
            $trimmed = $token.Trim()
            if ($trimmed) { $rawTokens.Add($trimmed) }
        }
    }

    if ($rawTokens.Count -eq 0) {
        $platformProp = $Policy.PSObject.Properties['Platform']?.Value
        if (-not [string]::IsNullOrWhiteSpace([string]$platformProp)) {
            foreach ($token in ([string]$platformProp -split ',')) {
                $trimmed = $token.Trim()
                if ($trimmed) { $rawTokens.Add($trimmed) }
            }
        }
    }

    if ($rawTokens.Count -eq 0) {
        $odataType = [string]($Policy.PSObject.Properties['@odata.type']?.Value)
        if (-not [string]::IsNullOrWhiteSpace($odataType)) {
            $rawTokens.Add($odataType)
        }
    }

    $normalized = [System.Collections.Generic.List[string]]::new()
    foreach ($token in $rawTokens) {
        $canonical = switch -Regex ($token) {
            'windows|win10|win11|win32' { 'Windows'; break }
            'macOS|macos|mac'           { 'macOS'; break }
            'iOS|ios|iPadOS|ipados'     { 'iOS'; break }
            'android|aosp'              { 'Android'; break }
            'linux'                     { 'Linux'; break }
            default                     { $null }
        }
        if ($canonical -and -not $normalized.Contains($canonical)) {
            $normalized.Add($canonical)
        }
    }

    if ($normalized.Count -eq 0) {
        return @('Unknown')
    }

    return @($normalized)
}

function Find-InTUIAssignmentOverlaps {
    <#
    .SYNOPSIS
        Finds targets (groups, All Devices, All Users) targeted by 2+ policies on overlapping platforms.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [array]$Policies
    )

    # Build map: TargetKey -> list of policy entries
    $targetPolicyMap = [ordered]@{}
    $groupNameCache = @{
        '__ALL_DEVICES__' = 'All Devices'
        '__ALL_USERS__'   = 'All Users'
    }

    foreach ($policy in $Policies) {
        $policyName = $policy.displayName ?? $policy.name ?? 'Unknown'
        $policyId = $policy.id ?? $policyName
        $platforms = @(Resolve-InTUIPolicyPlatforms -Policy $policy)

        $assignments = if ($policy.assignments) { @($policy.assignments) } else { @() }
        $seenTargetKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

        foreach ($assignment in $assignments) {
            $target = $assignment.target
            if ($null -eq $target) { continue }

            $targetType = [string]$target.'@odata.type'
            # An excluded group does not get the policy, so it cannot conflict
            if ($targetType -eq '#microsoft.graph.exclusionGroupAssignmentTarget') { continue }

            $targetKey = $null
            if ($targetType -eq '#microsoft.graph.allDevicesAssignmentTarget') {
                $targetKey = '__ALL_DEVICES__'
            }
            elseif ($targetType -eq '#microsoft.graph.allLicensedUsersAssignmentTarget') {
                $targetKey = '__ALL_USERS__'
            }
            elseif (-not [string]::IsNullOrWhiteSpace([string]$target.groupId)) {
                $targetKey = [string]$target.groupId
            }

            if (-not $targetKey -or -not $seenTargetKeys.Add($targetKey)) { continue }

            if (-not $targetPolicyMap.Contains($targetKey)) {
                $targetPolicyMap[$targetKey] = [System.Collections.Generic.List[object]]::new()
            }
            $targetPolicyMap[$targetKey].Add(@{
                Id        = $policyId
                Name      = $policyName
                Platforms = $platforms
            })
        }
    }

    # Find targets with 2+ policies on compatible platforms
    $conflicts = @()
    foreach ($targetKey in $targetPolicyMap.Keys) {
        $targetPolicies = $targetPolicyMap[$targetKey]
        if ($targetPolicies.Count -lt 2) { continue }

        $matchingPairs = [System.Collections.Generic.List[object]]::new()
        for ($i = 0; $i -lt $targetPolicies.Count; $i++) {
            for ($j = $i + 1; $j -lt $targetPolicies.Count; $j++) {
                $platformsA = @($targetPolicies[$i].Platforms)
                $platformsB = @($targetPolicies[$j].Platforms)

                $sharedPlatforms = @($platformsA | Where-Object { $_ -in $platformsB -and $_ -ne 'Unknown' })
                $conflictPlatform = $null
                if ($sharedPlatforms.Count -gt 0) {
                    $conflictPlatform = $sharedPlatforms -join ', '
                }
                elseif (($platformsA -contains 'Unknown') -or ($platformsB -contains 'Unknown')) {
                    $nonUnknown = @(($platformsA + $platformsB) | Where-Object { $_ -ne 'Unknown' } | Select-Object -Unique)
                    $conflictPlatform = if ($nonUnknown.Count -gt 0) { $nonUnknown -join ', ' } else { 'Unknown' }
                }

                if ($conflictPlatform) {
                    $matchingPairs.Add(@{
                        PolicyA  = $targetPolicies[$i].Name
                        PolicyB  = $targetPolicies[$j].Name
                        Platform = $conflictPlatform
                    })
                }
            }
        }

        if ($matchingPairs.Count -eq 0) { continue }

        # Resolve group name only when an actual platform-compatible overlap exists
        if (-not $groupNameCache.ContainsKey($targetKey)) {
            $group = Invoke-InTUIGraphRequest -Uri "/groups/${targetKey}?`$select=displayName"
            $groupNameCache[$targetKey] = if ($group.displayName) { $group.displayName } else { $targetKey }
        }
        $targetName = $groupNameCache[$targetKey]

        foreach ($pair in $matchingPairs) {
            $conflicts += [PSCustomObject]@{
                GroupName = $targetName
                PolicyA   = $pair.PolicyA
                PolicyB   = $pair.PolicyB
                Platform  = $pair.Platform
            }
        }
    }

    return $conflicts
}
