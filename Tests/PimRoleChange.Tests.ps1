#Requires -Modules Pester

BeforeAll {
    . "$PSScriptRoot/TestBootstrap.ps1"
    . $InTUITestBootstrap
}

Describe 'PIM Role Change Helpers' {
    BeforeEach {
        $script:Connected = $true
        $script:LastGraphError = $null
        $script:LogFilePath = $null
        $script:TenantId = 'tenant-id'
        $script:CloudEnvironment = 'Global'
        Set-InTUIGraphAuthModeState -AuthMode BrowserAuth
    }

    It 'Should require an activation duration before submitting activation requests' {
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            DisplayName      = 'Global Reader'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
            AppScopeId       = $null
        }

        { Invoke-InTUIPimRoleActivation -Roles @($role) -Reason 'INC12345 investigating a device' } |
            Should -Throw '*Activation duration is required*'
    }

    It 'Should reject activation durations over 24 hours before submitting activation requests' {
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            DisplayName      = 'Global Reader'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
            AppScopeId       = $null
        }

        { Invoke-InTUIPimRoleActivation -Roles @($role) -Hours 25 -Reason 'INC12345 investigating a device' } |
            Should -Throw '*Activation duration cannot exceed 24 hours*'
    }

    It 'Should continue activating remaining roles after one failure' {
        $roles = @(
            [pscustomobject]@{ Id = 'assignment-1'; DisplayName = 'Global Reader'; PrincipalId = 'user-1'; RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null },
            [pscustomobject]@{ Id = 'assignment-2'; DisplayName = 'Security Reader'; PrincipalId = 'user-1'; RoleDefinitionId = 'role-2'; DirectoryScopeId = '/'; AppScopeId = $null }
        )
        Mock Invoke-InTUIGraphRequest {
            $script:LastGraphError = [pscustomobject]@{ Message = 'Denied by policy' }
            return $null
        } -ParameterFilter { $Body.roleDefinitionId -eq 'role-1' }
        Mock Invoke-InTUIGraphRequest {
            return [pscustomobject]@{ id = 'request-2'; status = 'Granted' }
        } -ParameterFilter { $Body.roleDefinitionId -eq 'role-2' }

        $results = Invoke-InTUIPimRoleActivation -Roles $roles -Hours 1 -Reason 'INC12345 investigating a device'

        $results | Should -HaveCount 2
        $results[0].Status | Should -Be 'Failed'
        $results[0].Error | Should -Be 'Denied by policy'
        $results[0].Submitted | Should -BeTrue
        $results[1].Status | Should -Be 'Granted'
        $results[1].RequestId | Should -Be 'request-2'
        $results[1].Submitted | Should -BeTrue
    }

    It 'Should not submit activation requests for roles already active in the activation plan' {
        $roles = @(
            [pscustomobject]@{ Id = 'assignment-1'; DisplayName = 'Global Administrator'; PrincipalId = 'user-1'; RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null },
            [pscustomobject]@{ Id = 'assignment-2'; DisplayName = 'Global Reader'; PrincipalId = 'user-1'; RoleDefinitionId = 'role-2'; DirectoryScopeId = '/'; AppScopeId = $null }
        )
        $plan = New-InTUIPimActivationPlan -Roles $roles -ActiveRoles @($roles[0])
        Mock Invoke-InTUIGraphRequest {
            return [pscustomobject]@{ id = 'request-2'; status = 'Granted' }
        } -ParameterFilter { $Body.roleDefinitionId -eq 'role-2' }

        $results = Invoke-InTUIPimRoleActivation -Plan $plan -Hours 1 -Reason 'INC12345 investigating a device'

        $results | Should -HaveCount 2
        $results[0].RoleName | Should -Be 'Global Administrator'
        $results[0].Status | Should -Be 'Blocked'
        $results[0].Submitted | Should -BeFalse
        $results[1].RoleName | Should -Be 'Global Reader'
        $results[1].Status | Should -Be 'Granted'
        Should -Invoke Invoke-InTUIGraphRequest -Times 1 -Exactly
        Should -Invoke Invoke-InTUIGraphRequest -Times 0 -Exactly -ParameterFilter { $Body.roleDefinitionId -eq 'role-1' }
    }

    It 'Should keep blocked activation results terminal during active-role refresh' {
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            DisplayName      = 'Global Administrator'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
            AppScopeId       = $null
        }
        $plan = New-InTUIPimActivationPlan -Roles @($role) -ActiveRoles @($role)

        Update-InTUIPimActivationResultsFromActiveRoles -Results $plan.BlockedResults -ActiveRoles @($role)

        $plan.BlockedResults[0].Status | Should -Be 'Blocked'
        $plan.BlockedResults[0].Submitted | Should -BeFalse
    }

    It 'Should not log full reason text when activating roles' {
        $testLogDir = Join-Path $TestDrive "logs_$(Get-Random)"
        New-Item -Path $testLogDir -ItemType Directory -Force | Out-Null
        Initialize-InTUILog -LogDirectory $testLogDir
        $role = [pscustomobject]@{
            DisplayName      = 'Global Reader'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
            AppScopeId       = $null
        }
        Mock Invoke-InTUIGraphRequest {
            return [pscustomobject]@{ id = 'request-1'; status = 'Granted' }
        }

        Invoke-InTUIPimRoleActivation -Roles @($role) -Hours 1 -Reason 'INC12345 investigating highly sensitive customer issue'

        $content = Get-Content $script:LogFilePath -Raw
        $content | Should -Not -Match 'highly sensitive customer issue'
        $content | Should -Match 'redacted'
    }

    It 'Should not add deactivation-only schedule ids to activation log context' {
        $operationInfo = Get-InTUIPimRoleChangeOperation -Operation Activation
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            DisplayName      = 'Global Reader'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
        }

        $context = New-InTUIPimRoleChangeLogContext -Role $role -OperationInfo $operationInfo

        $context.ContainsKey('TargetScheduleId') | Should -BeFalse
    }

    It 'Should add target schedule ids to deactivation log context' {
        $operationInfo = Get-InTUIPimRoleChangeOperation -Operation Deactivation
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            DisplayName      = 'Global Reader'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
        }

        $context = New-InTUIPimRoleChangeLogContext -Role $role -OperationInfo $operationInfo

        $context.TargetScheduleId | Should -Be 'assignment-1'
    }

    It 'Should continue deactivating remaining roles after one failure' {
        $roles = @(
            [pscustomobject]@{ Id = 'assignment-1'; DisplayName = 'Global Reader'; PrincipalId = 'user-1'; RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null },
            [pscustomobject]@{ Id = 'assignment-2'; DisplayName = 'Security Reader'; PrincipalId = 'user-1'; RoleDefinitionId = 'role-2'; DirectoryScopeId = '/'; AppScopeId = $null }
        )
        Mock Invoke-InTUIGraphRequest {
            $script:LastGraphError = [pscustomobject]@{ Message = 'Denied by policy' }
            return $null
        } -ParameterFilter { $Body.roleDefinitionId -eq 'role-1' }
        Mock Invoke-InTUIGraphRequest {
            return [pscustomobject]@{ id = 'request-2'; status = 'Provisioned' }
        } -ParameterFilter { $Body.roleDefinitionId -eq 'role-2' }

        $results = Invoke-InTUIPimRoleDeactivation -Roles $roles -Reason 'Done'

        $results | Should -HaveCount 2
        $results[0].Status | Should -Be 'Failed'
        $results[0].Error | Should -Be 'Denied by policy'
        $results[0].Submitted | Should -BeTrue
        $results[1].Status | Should -Be 'Provisioned'
        $results[1].RequestId | Should -Be 'request-2'
        $results[1].Submitted | Should -BeTrue
    }

    It 'Should block deactivation requests for roles activated less than five minutes ago' {
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            DisplayName      = 'Global Administrator'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
            AppScopeId       = $null
            StartDateTime    = (Get-Date).ToUniversalTime().AddMinutes(-2).ToString('o')
        }
        Mock Invoke-InTUIGraphRequest { throw 'Graph should not be called for too-recent deactivation' }

        $results = Invoke-InTUIPimRoleDeactivation -Roles @($role) -Reason ''

        $results | Should -HaveCount 1
        $results[0].Status | Should -Be 'Blocked'
        $results[0].Error | Should -Match 'less than 5 minutes'
        $results[0].Submitted | Should -BeFalse
        Should -Invoke Invoke-InTUIGraphRequest -Times 0 -Exactly
    }

    It 'Should keep blocked deactivation results terminal during active-role refresh' {
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            DisplayName      = 'Global Administrator'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
            AppScopeId       = $null
            StartDateTime    = (Get-Date).ToUniversalTime().AddMinutes(-2).ToString('o')
        }
        $plan = New-InTUIPimDeactivationPlan -Roles @($role)

        Update-InTUIPimDeactivationResultsFromActiveRoles -Results $plan.BlockedResults -ActiveRoles @()

        $plan.BlockedResults[0].Status | Should -Be 'Blocked'
        $plan.BlockedResults[0].Submitted | Should -BeFalse
    }

    It 'Should mark deactivation results when active role disappears' {
        $result = [pscustomobject]@{
            Role      = [pscustomobject]@{ RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null }
            Status    = 'Provisioned'
            Submitted = $true
        }

        Update-InTUIPimDeactivationResultsFromActiveRoles -Results @($result) -ActiveRoles @()

        $result.Status | Should -Be 'Deactivated'
    }

    It 'Should ignore null active role refresh rows when marking deactivation results' {
        $result = [pscustomobject]@{
            Role      = [pscustomobject]@{ RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null }
            Status    = 'Provisioned'
            Submitted = $true
        }

        Update-InTUIPimDeactivationResultsFromActiveRoles -Results @($result) -ActiveRoles @($null)

        $result.Status | Should -Be 'Deactivated'
    }

    It 'Should ignore malformed active role refresh rows when marking activation results' {
        $result = [pscustomobject]@{
            Role      = [pscustomobject]@{ RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null }
            Status    = 'Granted'
            Submitted = $true
        }

        Update-InTUIPimActivationResultsFromActiveRoles -Results @($result) -ActiveRoles @($null, [pscustomobject]@{ DisplayName = 'Missing role id' })

        $result.Status | Should -Be 'Granted'
    }
}
