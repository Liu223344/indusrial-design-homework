SET NOCOUNT ON;
-- 运行于刚初始化的独立测试库。本脚本创建一组测试夹具。
DECLARE @Code nvarchar(50) = CONCAT(N'TEST-', NEWID());
DECLARE @Number nvarchar(50) = CONCAT(N'WO-', NEWID());
INSERT mes_exam.Material (Code, Name, Unit) VALUES (@Code, N'验收物料', N'个');
DECLARE @Material bigint = SCOPE_IDENTITY();

BEGIN TRY
    INSERT mes_exam.Material (Code, Name, Unit) VALUES (@Code, N'重复物料', N'个');
    THROW 51100, N'未拒绝重复物料编码。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() NOT IN (2601, 2627) THROW;
END CATCH;

INSERT mes_exam.WorkOrder (Number, MaterialId, Workshop, PlannedQuantity, PlannedStart, PlannedEnd)
VALUES (@Number, @Material, N'组装车间', 10, '2026-12-07T08:00:00', '2026-12-07T17:00:00');
DECLARE @Order bigint = SCOPE_IDENTITY();

BEGIN TRY
    INSERT mes_exam.WorkOrder (Number, MaterialId, Workshop, PlannedQuantity, PlannedStart, PlannedEnd)
    VALUES (@Number, @Material, N'组装车间', 10, '2026-12-07T08:00:00', '2026-12-07T17:00:00');
    THROW 51101, N'未拒绝重复工单号。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() NOT IN (2601, 2627) THROW;
END CATCH;

BEGIN TRY
    DELETE mes_exam.Material WHERE Id = @Material;
    THROW 51102, N'未拒绝删除被工单引用的物料。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 547 THROW;
END CATCH;

BEGIN TRY
    UPDATE mes_exam.WorkOrder SET PlannedQuantity = 0 WHERE Id = @Order;
    THROW 51103, N'未拒绝零计划量。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 547 THROW;
END CATCH;

BEGIN TRY
    UPDATE mes_exam.WorkOrder SET PlannedEnd = PlannedStart WHERE Id = @Order;
    THROW 51104, N'未拒绝计划起止时间相等。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 547 THROW;
END CATCH;

DECLARE @First uniqueidentifier = NEWID(), @Second uniqueidentifier = NEWID(), @Rejected uniqueidentifier = NEWID();
BEGIN TRY
    EXEC mes_exam.RecordProduction @Order, '00000000-0000-0000-0000-000000000000', 1, 0, N'组装一线', N'验收员';
    THROW 51110, N'未拒绝空报工请求编号。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 51008 THROW;
END CATCH

EXEC mes_exam.RecordProduction @Order, @First, 4, 1, N'组装一线', N'验收员';
EXEC mes_exam.RecordProduction @Order, @First, 4, 1, N'组装一线', N'验收员';
IF NOT EXISTS (
    SELECT 1 FROM mes_exam.WorkOrder WHERE Id = @Order AND Status = 1
        AND CompletedQuantity = 4 AND RejectedQuantity = 1 AND ActualStart IS NOT NULL AND ActualEnd IS NULL
)
    THROW 51105, N'首次报工或重复提交结果不符。', 1;

BEGIN TRY
    EXEC mes_exam.RecordProduction @Order, @Rejected, 7, 0, N'组装一线', N'验收员';
    THROW 51106, N'未拒绝超量报工。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 51006 THROW;
END CATCH;

EXEC mes_exam.RecordProduction @Order, @Second, 6, 0, N'组装一线', N'验收员';
IF NOT EXISTS (
    SELECT 1 FROM mes_exam.WorkOrder WHERE Id = @Order AND Status = 2
        AND CompletedQuantity = 10 AND RejectedQuantity = 1 AND ActualEnd >= ActualStart
)
    THROW 51107, N'达标后工单未完工。', 1;

BEGIN TRY
    EXEC mes_exam.RecordProduction @Order, @Rejected, 0, 1, N'组装一线', N'验收员';
    THROW 51108, N'未拒绝完工后的新增报工。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 51005 THROW;
END CATCH;

IF (SELECT COUNT(*) FROM mes_exam.ProductionReport WHERE WorkOrderId = @Order) <> 2
    THROW 51109, N'报工记录数量不符。', 1;

PRINT N'已验证：编码唯一、单号唯一、引用删除、计划量、计划时间、首次报工、重复提交、超量报工、完工流转和完工后报工拦截。';
