using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Filters;
using System;
using System.Collections.Generic;
using System.ComponentModel.DataAnnotations;
using System.Data;
using System.Data.SqlClient;
using System.Net;
using System.Threading;
using System.Threading.Tasks;

namespace WebClient.MesOrders
{
    [ApiController]
    [AllowAnonymous]
    [Route("mes-orders/api")]
    public sealed class MesOrdersController : Controller
    {
        private static readonly HashSet<string> AllowedUnits = new HashSet<string>(StringComparer.Ordinal)
        {
            "个", "台", "米", "PCS", "KG"
        };

        private static readonly HashSet<string> AllowedWorkshops = new HashSet<string>(StringComparer.Ordinal)
        {
            "机加工车间", "组装车间", "SMT车间"
        };

        [HttpGet("materials")]
        public Task<List<Dictionary<string, object>>> Materials(CancellationToken cancellationToken) =>
            Query("SELECT Id, Code, Name, Specification, Unit FROM mes_exam.Material ORDER BY Code", cancellationToken);

        [HttpPost("materials")]
        public Task<IActionResult> CreateMaterial(MaterialInput input, CancellationToken cancellationToken) =>
            SaveMaterial(null, input, cancellationToken);

        [HttpPut("materials/{id:long}")]
        public Task<IActionResult> UpdateMaterial(long id, MaterialInput input, CancellationToken cancellationToken) =>
            SaveMaterial(id, input, cancellationToken);

        [HttpDelete("materials/{id:long}")]
        public Task<IActionResult> DeleteMaterial(long id, CancellationToken cancellationToken) =>
            Change("DELETE mes_exam.Material WHERE Id=@id", cancellationToken, Id(id));

        [HttpGet("orders")]
        public Task<List<Dictionary<string, object>>> Orders(CancellationToken cancellationToken) =>
            Query(@"SELECT w.Id, w.Number, w.MaterialId, m.Code AS MaterialCode, m.Name AS MaterialName,
                       w.Workshop, w.Status, w.PlannedQuantity, w.CompletedQuantity, w.RejectedQuantity,
                       w.PlannedStart, w.PlannedEnd, w.ActualStart, w.ActualEnd
                    FROM mes_exam.WorkOrder AS w JOIN mes_exam.Material AS m ON m.Id=w.MaterialId
                    ORDER BY w.Id DESC", cancellationToken);

        [HttpPost("orders")]
        public Task<IActionResult> CreateOrder(OrderInput input, CancellationToken cancellationToken) =>
            SaveOrder(null, input, cancellationToken);

        [HttpPut("orders/{id:long}")]
        public Task<IActionResult> UpdateOrder(long id, OrderInput input, CancellationToken cancellationToken) =>
            SaveOrder(id, input, cancellationToken);

        [HttpDelete("orders/{id:long}")]
        public Task<IActionResult> DeleteOrder(long id, CancellationToken cancellationToken) =>
            Change("DELETE mes_exam.WorkOrder WHERE Id=@id AND Status=0", cancellationToken, Id(id));

        [HttpPost("orders/{id:long}/close")]
        public Task<IActionResult> CloseOrder(long id, CancellationToken cancellationToken) =>
            Change("UPDATE mes_exam.WorkOrder SET Status=3 WHERE Id=@id AND Status=2", cancellationToken, Id(id));

        [HttpGet("orders/{id:long}/reports")]
        public Task<List<Dictionary<string, object>>> Reports(long id, CancellationToken cancellationToken) =>
            Query(@"SELECT Id, AcceptedQuantity, RejectedQuantity, Line, OperatorName, ReportedAt
                    FROM mes_exam.ProductionReport WHERE WorkOrderId=@id ORDER BY Id DESC",
                cancellationToken, Id(id));

        [HttpPost("orders/{id:long}/reports")]
        public async Task<IActionResult> RecordReport(long id, ReportInput input, CancellationToken cancellationToken)
        {
            if (input.RequestId == Guid.Empty)
                return BadRequest(new { message = "报工请求编号不能为空。" });

            using var connection = OpenConnection();
            using var command = new SqlCommand("mes_exam.RecordProduction", connection)
            {
                CommandType = CommandType.StoredProcedure
            };
            command.Parameters.AddRange(new[]
            {
                Parameter("@WorkOrderId", SqlDbType.BigInt, id),
                Parameter("@RequestId", SqlDbType.UniqueIdentifier, input.RequestId),
                Parameter("@AcceptedQuantity", SqlDbType.Int, input.AcceptedQuantity),
                Parameter("@RejectedQuantity", SqlDbType.Int, input.RejectedQuantity),
                Text("@Line", 50, input.Line),
                Text("@OperatorName", 100, User.Identity?.IsAuthenticated == true ? User.Identity.Name : input.OperatorName)
            });
            try
            {
                await connection.OpenAsync(cancellationToken);
                await command.ExecuteNonQueryAsync(cancellationToken);
                return NoContent();
            }
            catch (SqlException error) when (IsBusinessError(error))
            {
                return BusinessError(error);
            }
        }

        public override void OnActionExecuting(ActionExecutingContext context)
        {
            var address = context.HttpContext.Connection.RemoteIpAddress;
            if (address == null || !IPAddress.IsLoopback(address.IsIPv4MappedToIPv6 ? address.MapToIPv4() : address))
            {
                context.Result = new StatusCodeResult(403);
                return;
            }
            if (!string.Equals(context.HttpContext.Request.Method, "GET", StringComparison.OrdinalIgnoreCase)
                && context.HttpContext.Request.Headers["X-Mes-Orders"] != "1")
            {
                context.Result = new BadRequestObjectResult(new { message = "缺少课程模块请求标记。" });
            }
        }

        private Task<IActionResult> SaveMaterial(long? id, MaterialInput input, CancellationToken cancellationToken)
        {
            if (!AllowedUnits.Contains(input.Unit?.Trim() ?? string.Empty))
                return Task.FromResult<IActionResult>(BadRequest(new { message = "单位必须是：个、台、米、PCS、KG。" }));

            const string insert = "INSERT mes_exam.Material (Code, Name, Specification, Unit) VALUES (@code,@name,@spec,@unit)";
            const string update = "UPDATE mes_exam.Material SET Code=@code,Name=@name,Specification=@spec,Unit=@unit WHERE Id=@id";
            return Change(id.HasValue ? update : insert, cancellationToken,
                Parameter("@id", SqlDbType.BigInt, id), Text("@code", 50, input.Code),
                Text("@name", 100, input.Name), Text("@spec", 100, input.Specification), Text("@unit", 10, input.Unit));
        }

        private Task<IActionResult> SaveOrder(long? id, OrderInput input, CancellationToken cancellationToken)
        {
            if (!AllowedWorkshops.Contains(input.Workshop?.Trim() ?? string.Empty))
                return Task.FromResult<IActionResult>(BadRequest(new { message = "车间必须是：机加工车间、组装车间、SMT车间。" }));

            if (input.PlannedEnd <= input.PlannedStart)
                return Task.FromResult<IActionResult>(BadRequest(new { message = "计划结束时间必须晚于计划开始时间。" }));

            const string insert = @"INSERT mes_exam.WorkOrder
                (Number,MaterialId,Workshop,PlannedQuantity,PlannedStart,PlannedEnd)
                VALUES (@number,@material,@workshop,@quantity,@start,@end)";
            const string update = @"UPDATE mes_exam.WorkOrder SET Number=@number,MaterialId=@material,
                Workshop=@workshop,PlannedQuantity=@quantity,PlannedStart=@start,PlannedEnd=@end
                WHERE Id=@id AND Status=0";
            return Change(id.HasValue ? update : insert, cancellationToken,
                Parameter("@id", SqlDbType.BigInt, id), Text("@number", 50, input.Number),
                Parameter("@material", SqlDbType.BigInt, input.MaterialId), Text("@workshop", 20, input.Workshop),
                Parameter("@quantity", SqlDbType.Int, input.PlannedQuantity),
                Parameter("@start", SqlDbType.DateTime2, input.PlannedStart),
                Parameter("@end", SqlDbType.DateTime2, input.PlannedEnd));
        }

        private async Task<IActionResult> Change(string sql, CancellationToken cancellationToken, params SqlParameter[] parameters)
        {
            using var connection = OpenConnection();
            using var command = new SqlCommand(sql, connection);
            command.Parameters.AddRange(parameters);
            try
            {
                await connection.OpenAsync(cancellationToken);
                var affected = await command.ExecuteNonQueryAsync(cancellationToken);
                if (affected == 0)
                    return Conflict(new { message = "记录不存在，或当前工单状态不允许该操作。" });
                return NoContent();
            }
            catch (SqlException error) when (IsBusinessError(error))
            {
                return BusinessError(error);
            }
        }

        private static async Task<List<Dictionary<string, object>>> Query(
            string sql, CancellationToken cancellationToken, params SqlParameter[] parameters)
        {
            using var connection = OpenConnection();
            using var command = new SqlCommand(sql, connection);
            command.Parameters.AddRange(parameters);
            await connection.OpenAsync(cancellationToken);
            using var reader = await command.ExecuteReaderAsync(cancellationToken);
            var rows = new List<Dictionary<string, object>>();
            while (await reader.ReadAsync(cancellationToken))
            {
                var row = new Dictionary<string, object>();
                for (var index = 0; index < reader.FieldCount; index++)
                {
                    var name = reader.GetName(index);
                    row.Add(char.ToLowerInvariant(name[0]) + name.Substring(1), reader.IsDBNull(index) ? null : reader.GetValue(index));
                }
                rows.Add(row);
            }
            return rows;
        }

        private static SqlConnection OpenConnection() =>
            new SqlConnection(Environment.GetEnvironmentVariable("MES_ORDERS_CONNECTION")
                ?? throw new InvalidOperationException("缺少 MES_ORDERS_CONNECTION 配置。"));

        private static SqlParameter Id(long value) => Parameter("@id", SqlDbType.BigInt, value);

        private static SqlParameter Parameter(string name, SqlDbType type, object value) =>
            new SqlParameter(name, type) { Value = value ?? DBNull.Value };

        private static SqlParameter Text(string name, int size, string value) =>
            new SqlParameter(name, SqlDbType.NVarChar, size) { Value = (object)value?.Trim() ?? DBNull.Value };

        private static bool IsBusinessError(SqlException error) =>
            error.Number == 547 || error.Number == 2601 || error.Number == 2627
            || (error.Number >= 51001 && error.Number <= 51008);

        private IActionResult BusinessError(SqlException error)
        {
            if (error.Number == 2601 || error.Number == 2627)
                return Conflict(new { message = "物料编码、工单号或报工请求编号已存在。" });
            if (error.Number == 547)
                return Conflict(new { message = "有关联记录限制此操作，或输入不符合业务规则。" });
            return BadRequest(new { message = error.Message });
        }
    }

    public sealed class MaterialInput
    {
        [Required, StringLength(50)] public string Code { get; set; }
        [Required, StringLength(100)] public string Name { get; set; }
        [StringLength(100)] public string Specification { get; set; }
        [Required, StringLength(10)] public string Unit { get; set; }
    }

    public sealed class OrderInput
    {
        [Required, StringLength(50)] public string Number { get; set; }
        [Range(typeof(long), "1", "9223372036854775807")] public long MaterialId { get; set; }
        [Required, StringLength(20)] public string Workshop { get; set; }
        [Range(1, int.MaxValue)] public int PlannedQuantity { get; set; }
        public DateTime PlannedStart { get; set; }
        public DateTime PlannedEnd { get; set; }
    }

    public sealed class ReportInput
    {
        public Guid RequestId { get; set; }
        [Range(0, int.MaxValue)] public int AcceptedQuantity { get; set; }
        [Range(0, int.MaxValue)] public int RejectedQuantity { get; set; }
        [Required, StringLength(50)] public string Line { get; set; }
        [StringLength(100)] public string OperatorName { get; set; }
    }
}
