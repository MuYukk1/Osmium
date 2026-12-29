# Run in PowerShell 7 on Windows, passing a release build of Osmium.Core.dll.
# The channels here never open a network connection.
param([Parameter(Mandatory)][string]$CoreDll)
$ErrorActionPreference = 'Stop'
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $CoreDll).Path)
$instance = [Reflection.BindingFlags]'NonPublic,Public,Instance'
$static = [Reflection.BindingFlags]'NonPublic,Static'
$type = $assembly.GetType('Osmium.Core.Network.SignalingClient', $true)
$installation = $assembly.GetType('Osmium.Core.Network.SignalingInstallation', $true)
$open = $installation.GetMethod('Open', $static)
$identifier = $installation.GetProperty('Id', $instance)
$persistent = $installation.GetProperty('Persistent', $instance)
$folder = [IO.Directory]::CreateTempSubdirectory('OsmiumRegistration-')
function Assert-Registration([bool]$ok, [string]$reason) {
    if (!$ok) { throw $reason }
}

$lease = $other = $copy = $client = $log = $http = $null
$channels = [Collections.Generic.List[IDisposable]]::new()
try {
    $paths = @($folder.FullName, [IO.Path]::Combine($folder.FullName, 'app'))
    $lease = $open.Invoke($null, $paths)
    $id = $identifier.GetValue($lease)
    Assert-Registration ($persistent.GetValue($lease) -and $id.Length -eq 32) 'Instance persistence unavailable'
    $other = $open.Invoke($null, $paths)
    Assert-Registration (!$persistent.GetValue($other) -and $identifier.GetValue($other) -ne $id) 'Concurrent client reused identity'
    $copy = $open.Invoke($null, @($folder.FullName, [IO.Path]::Combine($folder.FullName, 'copy')))
    Assert-Registration ($persistent.GetValue($copy) -and $identifier.GetValue($copy) -ne $id) 'Installations share an instance'
    $lease.Dispose()
    $lease = $open.Invoke($null, $paths)
    Assert-Registration ($identifier.GetValue($lease) -eq $id) 'Restart changed the instance'

    $log = [Osmium.Core.Services.LoggingService]::new($folder.FullName)
    $client = [Osmium.Core.Network.SignalingClient]::new($log)
    $http = [Net.Http.HttpMessageInvoker]::new([Net.Http.HttpClientHandler]::new())
    $resolver = $type.GetField('_routeIpv4', $instance).GetValue($client)
    $resolver.GetType().GetField('_updatedAt', $instance).SetValue($resolver, [Environment]::TickCount64)
    $channelType = $assembly.GetType('Osmium.Core.Network.HttpsSignalChannel')
    $registrationType = $type.GetNestedType('Registration', [Reflection.BindingFlags]::NonPublic)
    $receive = $type.GetMethod('ProcessMessage', $instance)
    function New-RegistrationAttempt {
        $socket = $channelType.GetConstructors($instance)[0].Invoke(@([uri]'https://example.invalid/', $http))
        $channels.Add($socket)
        $state = $registrationType.GetConstructors($instance)[0].Invoke(@($socket))
        $type.GetField('_ws', $instance).SetValue($client, $socket)
        $type.GetField('_registration', $instance).SetValue($client, $state)
        $type.GetField('_registerInFlight', $instance).SetValue($client, $true)
        $pending = $registrationType.GetMethod('Begin', $instance).Invoke($state, $null)
        return [pscustomobject]@{ Socket=$socket; State=$state; Pending=$pending }
    }

    $a = New-RegistrationAttempt
    $receive.Invoke($client, @($a.Socket, '{"type":"error","sessionId":"other","code":4001}'))
    Assert-Registration (!$a.Pending.Task.IsCompleted) 'Session error interrupted registration'
    $receive.Invoke($client, @($a.Socket, '{"type":"error","sessionId":null,"code":4024,"message":"sensitive"}'))
    Assert-Registration ($a.Pending.Task.IsCompletedSuccessfully -and !$a.Pending.Task.Result) 'Conflict was not delivered immediately'
    Assert-Registration ($registrationType.GetField('RetryMs', $instance).GetValue($a.State) -ge 1000) 'Conflict backoff missing'

    $b = New-RegistrationAttempt
    $receive.Invoke($client, @($a.Socket, '{"type":"error","code":4024}'))
    Assert-Registration (!$b.Pending.Task.IsCompleted) 'Stale channel rejected current request'
    $receive.Invoke($client, @($b.Socket, '{"type":"error","code":"4001","retryAfterMs":17000}'))
    Assert-Registration ($registrationType.GetField('RetryMs', $instance).GetValue($b.State) -eq 17000) 'Server cooldown ignored'
    $c = New-RegistrationAttempt
    $receive.Invoke($client, @($c.Socket, '{"type":"registered","accountAuthenticated":false}'))
    Assert-Registration ($c.Pending.Task.IsCompletedSuccessfully -and $c.Pending.Task.Result) 'Registration did not succeed'
    $messages = $log.GetRecentLines() -join "`n"
    Assert-Registration ($messages -match 'firstReply=registered' -and $messages -match 'code=4024' -and
        $messages -notmatch 'sensitive' -and !$messages.Contains($id)) 'Unsafe or missing diagnostics'
    $d = New-RegistrationAttempt
    $watch = $type.GetMethod('WatchRegistrationAsync', $instance).Invoke($client, @($d.Socket, $d.Pending))
    $client.Stop()
    Assert-Registration ($watch.Wait(1000) -and !$d.Pending.Task.Result) 'Stop left a registration pending'
    $e = New-RegistrationAttempt
    $watch = $type.GetMethod('WatchRegistrationAsync', $instance).Invoke($client, @($e.Socket, $e.Pending))
    Assert-Registration ($watch.Wait(6000) -and !$e.Pending.Task.Result) 'Silent channel did not time out'
    Write-Output 'Signaling registration tests passed.'
}
finally {
    foreach ($resource in @($client, $log, $lease, $copy, $other, $http) + $channels.ToArray()) {
        if ($null -ne $resource) { $resource.Dispose() }
    }
    if ($folder.Parent.FullName -eq [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -and
        $folder.Name.StartsWith('OsmiumRegistration-')) {
        Remove-Item -LiteralPath $folder.FullName -Recurse -Force
    }
}
