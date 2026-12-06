[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string]$SmomRoot,

    [ValidatePattern('^[a-zA-Z][a-zA-Z0-9_]{0,100}$')]
    [string]$Database = 'MES_Orders_Training'
)

$ErrorActionPreference = 'Stop'
$SmomRoot = (Resolve-Path -LiteralPath $SmomRoot).Path
$startup = Join-Path $SmomRoot 'Common/WebClient/Startup.cs'
$webRoot = Join-Path $SmomRoot 'Projects/SMOM/WebClient'
$project = Join-Path $webRoot 'WebClient.csproj'
$domainHost = Join-Path $SmomRoot 'Projects/SMOM/SIE.WebApiHost/SIE.WebApiHost.csproj'
foreach ($path in @($startup, $project, $domainHost)) {
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "SMOM V10.1 file not found: $path"
    }
}

$source = [IO.File]::ReadAllText($startup)
$serviceMarker = 'services.AddControllers().AddApplicationPart(typeof(WebClient.MesOrders.MesOrdersController).Assembly);'
$routeMarker = 'endpoints.MapControllers(); // MES orders training routes'
if (!$source.Contains($serviceMarker)) {
    if (!$source.Contains('//tips 添加 SignalR中间件')) { throw 'Unexpected SMOM service configuration.' }
    $source = $source.Replace('//tips 添加 SignalR中间件', "$serviceMarker`r`n            //tips 添加 SignalR中间件")
}
if (!$source.Contains($routeMarker)) {
    if (!$source.Contains('//类型指定泛型方法来调用')) { throw 'Unexpected SMOM route configuration.' }
    $source = $source.Replace('//类型指定泛型方法来调用', "$routeMarker`r`n                //类型指定泛型方法来调用")
}

$sourceDir = Join-Path $webRoot 'MesOrders'
$staticDir = Join-Path $webRoot 'wwwroot/mes-orders'
New-Item -ItemType Directory -Path $sourceDir,$staticDir -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'src/MesOrders/MesOrdersController.cs') -Destination $sourceDir -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'src/MesOrders/index.html') -Destination $staticDir -Force
[IO.File]::WriteAllText($startup, $source)

$projectSource = [IO.File]::ReadAllText($project)
if (!$projectSource.Contains('wwwroot\mes-orders\index.html')) {
    $contentEntry = @'
  <ItemGroup>
    <Content Update="wwwroot\mes-orders\index.html" CopyToOutputDirectory="PreserveNewest" />
  </ItemGroup>
'@
    [IO.File]::WriteAllText($project, $projectSource.Replace('</Project>', "$contentEntry`r`n</Project>"))
}

$server = '(localdb)\MSSQLLocalDB'
& sqlcmd -S $server -d master -E -b -Q "IF DB_ID(N'$Database') IS NULL CREATE DATABASE [$Database];"
if ($LASTEXITCODE -ne 0) { throw 'Could not initialize the course business database.' }
& sqlcmd -S $server -d $Database -E -b -f 65001 -i (Join-Path $PSScriptRoot 'database/001_mes_orders.sql')
if ($LASTEXITCODE -ne 0) { throw 'Could not install the MES database schema.' }

$solutionDir = $SmomRoot.TrimEnd('\') + '\'
foreach ($file in @($domainHost, $project)) {
    & dotnet build $file "-p:SolutionDir=$solutionDir" -p:NuGetAudit=false
    if ($LASTEXITCODE -ne 0) { throw "Build failed: $file" }
}

Write-Output "MES_ORDERS_CONNECTION=Server=$server;Database=$Database;Integrated Security=True;Encrypt=False"
