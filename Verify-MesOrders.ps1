[CmdletBinding()]
param(
    [uri]$BaseUri = 'http://localhost:8090/mes-orders/',
    [string]$ResultPath,
    [Microsoft.PowerShell.Commands.WebRequestSession]$WebSession
)

$ErrorActionPreference = 'Stop'
$cases = [Collections.Generic.List[object]]::new()

function Invoke-Api {
    param([string]$Path, [string]$Method = 'GET', [object]$Body, [int]$Expected = 200)
    $options = @{
        Uri = [uri]::new($BaseUri, "api/$Path")
        Method = $Method
        Headers = @{ 'X-Mes-Orders' = '1' }
        SkipHttpErrorCheck = $true
    }
    if ($null -ne $Body) {
        $options.ContentType = 'application/json; charset=utf-8'
        $options.Body = $Body | ConvertTo-Json -Compress
    }
    if ($WebSession) { $options.WebSession = $WebSession }
    $response = Invoke-WebRequest @options
    if ($response.StatusCode -ne $Expected) {
        throw "$Method $Path : expected $Expected, got $($response.StatusCode)"
    }
    if ($response.Content -and $response.StatusCode -eq 200) {
        $bodyText = if ($response.Content -is [byte[]]) {
            [Text.Encoding]::UTF8.GetString($response.Content)
        } else { $response.Content }
        ConvertFrom-Json -InputObject $bodyText
    }
}

function Test-Case {
    param([string]$Id, [string]$Name, [string]$Expected, [scriptblock]$Run)
    try {
        $actual = & $Run
        $result = '通过'
    } catch {
        $actual = $_.Exception.Message
        $result = '失败'
    }
    $cases.Add([pscustomobject]@{
        Id = $Id
        Name = $Name
        Expected = $Expected
        Actual = ($actual -join ' ')
        Result = $result
        Execution = 'PowerShell 自动化用例（本机运行）'
    })
}

$tag = [Guid]::NewGuid().ToString('N').Substring(0, 8)
$material = @{ code = "MAT-$tag"; name = '演示物料'; specification = 'M8'; unit = '个' }
try {
    Test-Case UI-01 '网页入口' 'HTTP 200，包含订单管理页面' {
        $page = Invoke-WebRequest ([uri]::new($BaseUri, 'index.html'))
        if ($page.Content -notmatch 'id="material-form"') { throw '未找到物料表单。' }
        'HTTP 200，存在物料表单'
    }
    Test-Case MAT-01 '新增物料' 'HTTP 204，能在列表中查询到物料' {
        Invoke-Api materials POST $material 204
        $script:materialId = (Invoke-Api materials | Where-Object code -eq $material.code).id
        if (!$materialId) { throw '未找到新增物料。' }
        "物料 ID $materialId，可在列表查询"
    }
    Test-Case MAT-02 '重复物料编码' 'HTTP 409' {
        Invoke-Api materials POST $material 409
        'HTTP 409'
    }
    Test-Case MAT-03 '物料名称必填' 'HTTP 400' {
        $invalid = $material.Clone()
        $invalid.name = ''
        Invoke-Api materials POST $invalid 400
        'HTTP 400'
    }
    Test-Case MAT-04 '修改物料规格' 'HTTP 204，列表规格更新为 M10' {
        $updated = $material.Clone()
        $updated.specification = 'M10'
        Invoke-Api "materials/$materialId" PUT $updated 204
        if ((Invoke-Api materials | Where-Object id -eq $materialId).specification -ne 'M10') { throw '规格未更新。' }
        'HTTP 204，规格 M10'
    }
    Test-Case MAT-05 '删除未被引用的物料' 'HTTP 204，列表中已删除' {
        $temporary = $material.Clone()
        $temporary.code += '-DEL'
        Invoke-Api materials POST $temporary 204
        $id = (Invoke-Api materials | Where-Object code -eq $temporary.code).id
        Invoke-Api "materials/$id" DELETE -Expected 204
        if (Invoke-Api materials | Where-Object id -eq $id) { throw '物料仍存在。' }
        'HTTP 204，物料已删除'
    }
    Test-Case MAT-08 '拒绝非法物料单位' 'HTTP 400，列表中无该物料' {
        $invalid = $material.Clone()
        $invalid.code += '-UNIT'
        $invalid.unit = '箱'
        Invoke-Api materials POST $invalid 400
        if (Invoke-Api materials | Where-Object code -eq $invalid.code) { throw '出现非法单位物料。' }
        'HTTP 400，无新增物料'
    }

    $order = @{
        number = "WO-$tag"; materialId = $materialId; workshop = '组装车间'; plannedQuantity = 10
        plannedStart = '2026-12-14T08:00'; plannedEnd = '2026-12-14T17:00'
    }
    Test-Case WO-01 '使用物料新建工单' 'HTTP 204，初始状态发放' {
        Invoke-Api orders POST $order 204
        $created = Invoke-Api orders | Where-Object number -eq $order.number
        if (!$created -or $created.status -ne 0) { throw '未建立发放状态的工单。' }
        $script:orderId = $created.id
        "工单 ID $orderId，发放"
    }
    Test-Case MAT-06 '删除被引用物料' 'HTTP 409' {
        Invoke-Api "materials/$materialId" DELETE -Expected 409
        'HTTP 409'
    }
    Test-Case MAT-07 '物料编码必填' 'HTTP 400' {
        $invalid = $material.Clone()
        $invalid.code = ''
        Invoke-Api materials POST $invalid 400
        'HTTP 400'
    }
    Test-Case WO-02 '重复工单号' 'HTTP 409' {
        Invoke-Api orders POST $order 409
        'HTTP 409'
    }
    Test-Case WO-03 '计划数量为 0' 'HTTP 400' {
        $invalid = $order.Clone()
        $invalid.number += '-ZERO'
        $invalid.plannedQuantity = 0
        Invoke-Api orders POST $invalid 400
        'HTTP 400'
    }
    Test-Case WO-04 '计划起止相同' 'HTTP 400' {
        $invalid = $order.Clone()
        $invalid.number += '-DATE'
        $invalid.plannedEnd = $invalid.plannedStart
        Invoke-Api orders POST $invalid 400
        'HTTP 400'
    }
    Test-Case WO-05 '修改发放工单' 'HTTP 204，车间改为 SMT车间' {
        $updated = $order.Clone()
        $updated.workshop = 'SMT车间'
        Invoke-Api "orders/$orderId" PUT $updated 204
        if ((Invoke-Api orders | Where-Object id -eq $orderId).workshop -ne 'SMT车间') { throw '车间未更新。' }
        'HTTP 204，SMT车间'
    }
    Test-Case WO-06 '删除发放工单' 'HTTP 204，列表中已删除' {
        $temporary = $order.Clone()
        $temporary.number += '-DEL'
        Invoke-Api orders POST $temporary 204
        $id = (Invoke-Api orders | Where-Object number -eq $temporary.number).id
        Invoke-Api "orders/$id" DELETE -Expected 204
        if (Invoke-Api orders | Where-Object id -eq $id) { throw '工单仍存在。' }
        'HTTP 204，工单已删除'
    }
    Test-Case WO-07 '工单号必填' 'HTTP 400' {
        $invalid = $order.Clone()
        $invalid.number = ''
        Invoke-Api orders POST $invalid 400
        'HTTP 400'
    }
    Test-Case WO-08 '拒绝不存在的物料引用' 'HTTP 409，列表中无该工单' {
        $invalid = $order.Clone()
        $invalid.number += '-FK'
        $invalid.materialId = [long]::MaxValue
        Invoke-Api orders POST $invalid 409
        if (Invoke-Api orders | Where-Object number -eq $invalid.number) { throw '出现无效关联工单。' }
        'HTTP 409，无新增工单'
    }
    Test-Case WO-09 '拒绝非法车间' 'HTTP 400，列表中无该工单' {
        $invalid = $order.Clone()
        $invalid.number += '-WORKSHOP'
        $invalid.workshop = '不存在车间'
        Invoke-Api orders POST $invalid 400
        if (Invoke-Api orders | Where-Object number -eq $invalid.number) { throw '出现非法车间工单。' }
        'HTTP 400，无新增工单'
    }
    $report = @{ requestId = [Guid]::NewGuid(); acceptedQuantity = 4; rejectedQuantity = 1; line = '组装一线'; operatorName = '自动验收' }
    Test-Case REP-01 '报工数量不能为负数' 'HTTP 400，未新增明细' {
        $invalid = $report.Clone()
        $invalid.acceptedQuantity = -1
        Invoke-Api "orders/$orderId/reports" POST $invalid 400
        if (@(Invoke-Api "orders/$orderId/reports").Count -ne 0) { throw '出现无效报工。' }
        'HTTP 400，无新增明细'
    }
    Test-Case REP-02 '合格数与不合格数不能同时为 0' 'HTTP 400，工单仍为发放' {
        $invalid = $report.Clone()
        $invalid.acceptedQuantity = 0
        $invalid.rejectedQuantity = 0
        Invoke-Api "orders/$orderId/reports" POST $invalid 400
        if ((Invoke-Api orders | Where-Object id -eq $orderId).status -ne 0) { throw '无效报工改变了工单状态。' }
        'HTTP 400，发放状态未变'
    }
    Test-Case REP-03 '空的报工请求编号' 'HTTP 400，未新增明细' {
        $invalid = $report.Clone()
        $invalid.requestId = [Guid]::Empty
        Invoke-Api "orders/$orderId/reports" POST $invalid 400
        if (@(Invoke-Api "orders/$orderId/reports").Count -ne 0) { throw '出现空请求编号报工。' }
        'HTTP 400，无新增明细'
    }
    Test-Case REP-04 '缺少报工请求编号' 'HTTP 400，未新增明细' {
        $invalid = @{ acceptedQuantity = 1; rejectedQuantity = 0; line = '组装一线'; operatorName = '自动验收' }
        Invoke-Api "orders/$orderId/reports" POST $invalid 400
        if (@(Invoke-Api "orders/$orderId/reports").Count -ne 0) { throw '出现缺少请求编号报工。' }
        'HTTP 400，无新增明细'
    }
    Test-Case E2E-01 '首次报工推进状态' '生产中，累计合格 4、累计不合格 1' {
        Invoke-Api "orders/$orderId/reports" POST $report 204
        $current = Invoke-Api orders | Where-Object id -eq $orderId
        if ($current.status -ne 1 -or $current.completedQuantity -ne 4 -or $current.rejectedQuantity -ne 1) { throw '报工后数量或状态错误。' }
        '生产中，4 合格，1 不合格'
    }
    Test-Case E2E-02 '重复报工和超量报工' '重复提交 204 幂等，超量 400，记录仍只有一条' {
        Invoke-Api "orders/$orderId/reports" POST $report 204
        $overflow = $report.Clone()
        $overflow.requestId = [Guid]::NewGuid()
        $overflow.acceptedQuantity = 7
        Invoke-Api "orders/$orderId/reports" POST $overflow 400
        if (@(Invoke-Api "orders/$orderId/reports").Count -ne 1) { throw '出现额外报工记录。' }
        '重复 204、超量 400、记录 1 条'
    }
    Test-Case E2E-03 '达标完工、限制再报工并关闭' '完工后再报工 400，关闭后状态为关闭' {
        $last = $report.Clone()
        $last.requestId = [Guid]::NewGuid()
        $last.acceptedQuantity = 6
        $last.rejectedQuantity = 0
        Invoke-Api "orders/$orderId/reports" POST $last 204
        $finished = Invoke-Api orders | Where-Object id -eq $orderId
        if ($finished.status -ne 2 -or $finished.completedQuantity -ne 10 -or !$finished.actualEnd) { throw '工单完工数据异常。' }
        $last.requestId = [Guid]::NewGuid()
        Invoke-Api "orders/$orderId/reports" POST $last 400
        Invoke-Api "orders/$orderId/close" POST -Expected 204
        if ((Invoke-Api orders | Where-Object id -eq $orderId).status -ne 3) { throw '工单未关闭。' }
        '完工数量 10，再报工 400，工单已关闭'
    }
} finally {
    if ($ResultPath) { $cases | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $ResultPath -Encoding utf8 }
    $cases | Format-Table Id,Name,Result,Actual -AutoSize
}
if ($cases.Result -contains '失败') { throw 'MES 验收包含失败用例。' }
