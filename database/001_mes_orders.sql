SET XACT_ABORT ON;

BEGIN TRANSACTION;

IF SCHEMA_ID(N'mes_exam') IS NULL
    EXEC(N'CREATE SCHEMA mes_exam');

IF OBJECT_ID(N'mes_exam.Material', N'U') IS NULL
BEGIN
    CREATE TABLE mes_exam.Material
    (
        Id bigint IDENTITY(1, 1) NOT NULL CONSTRAINT PK_MesExam_Material PRIMARY KEY,
        Code nvarchar(50) NOT NULL CONSTRAINT UQ_MesExam_Material_Code UNIQUE,
        Name nvarchar(100) NOT NULL,
        Specification nvarchar(100) NULL,
        Unit nvarchar(10) NOT NULL,
        CreatedAt datetime2(0) NOT NULL CONSTRAINT DF_MesExam_Material_CreatedAt DEFAULT SYSUTCDATETIME(),
        CONSTRAINT CK_MesExam_Material_Code CHECK (LEN(LTRIM(RTRIM(Code))) > 0),
        CONSTRAINT CK_MesExam_Material_Name CHECK (LEN(LTRIM(RTRIM(Name))) > 0),
        CONSTRAINT CK_MesExam_Material_Unit CHECK (Unit IN (N'个', N'台', N'米', N'PCS', N'KG'))
    );
END;

IF OBJECT_ID(N'mes_exam.WorkOrder', N'U') IS NULL
BEGIN
    CREATE TABLE mes_exam.WorkOrder
    (
        Id bigint IDENTITY(1, 1) NOT NULL CONSTRAINT PK_MesExam_WorkOrder PRIMARY KEY,
        Number nvarchar(50) NOT NULL CONSTRAINT UQ_MesExam_WorkOrder_Number UNIQUE,
        MaterialId bigint NOT NULL,
        Workshop nvarchar(20) NOT NULL,
        Status tinyint NOT NULL CONSTRAINT DF_MesExam_WorkOrder_Status DEFAULT 0,
        PlannedQuantity int NOT NULL,
        CompletedQuantity int NOT NULL CONSTRAINT DF_MesExam_WorkOrder_Completed DEFAULT 0,
        RejectedQuantity int NOT NULL CONSTRAINT DF_MesExam_WorkOrder_Rejected DEFAULT 0,
        PlannedStart datetime2(0) NOT NULL,
        PlannedEnd datetime2(0) NOT NULL,
        ActualStart datetime2(0) NULL,
        ActualEnd datetime2(0) NULL,
        CONSTRAINT FK_MesExam_WorkOrder_Material FOREIGN KEY (MaterialId) REFERENCES mes_exam.Material (Id),
        CONSTRAINT CK_MesExam_WorkOrder_Number CHECK (LEN(LTRIM(RTRIM(Number))) > 0),
        CONSTRAINT CK_MesExam_WorkOrder_Workshop CHECK (Workshop IN (N'机加工车间', N'组装车间', N'SMT车间')),
        -- 0 发放，1 生产中，2 完工，3 关闭
        CONSTRAINT CK_MesExam_WorkOrder_Status CHECK (Status BETWEEN 0 AND 3),
        CONSTRAINT CK_MesExam_WorkOrder_Quantities CHECK
            (PlannedQuantity > 0 AND CompletedQuantity BETWEEN 0 AND PlannedQuantity AND RejectedQuantity >= 0),
        CONSTRAINT CK_MesExam_WorkOrder_PlannedDates CHECK (PlannedEnd > PlannedStart)
    );
    CREATE INDEX IX_MesExam_WorkOrder_MaterialId ON mes_exam.WorkOrder (MaterialId);
END;

IF OBJECT_ID(N'mes_exam.ProductionReport', N'U') IS NULL
BEGIN
    CREATE TABLE mes_exam.ProductionReport
    (
        Id bigint IDENTITY(1, 1) NOT NULL CONSTRAINT PK_MesExam_ProductionReport PRIMARY KEY,
        RequestId uniqueidentifier NOT NULL CONSTRAINT UQ_MesExam_ProductionReport_Request UNIQUE,
        WorkOrderId bigint NOT NULL,
        AcceptedQuantity int NOT NULL,
        RejectedQuantity int NOT NULL,
        Line nvarchar(50) NOT NULL,
        OperatorName nvarchar(100) NOT NULL,
        ReportedAt datetime2(0) NOT NULL,
        CONSTRAINT FK_MesExam_ProductionReport_Order FOREIGN KEY (WorkOrderId) REFERENCES mes_exam.WorkOrder (Id),
        CONSTRAINT CK_MesExam_ProductionReport_Quantities CHECK
            (AcceptedQuantity >= 0 AND RejectedQuantity >= 0 AND (AcceptedQuantity > 0 OR RejectedQuantity > 0)),
        CONSTRAINT CK_MesExam_ProductionReport_Line CHECK (LEN(LTRIM(RTRIM(Line))) > 0),
        CONSTRAINT CK_MesExam_ProductionReport_Operator CHECK (LEN(LTRIM(RTRIM(OperatorName))) > 0)
    );
    CREATE INDEX IX_MesExam_ProductionReport_WorkOrderId ON mes_exam.ProductionReport (WorkOrderId, Id);
END;

COMMIT TRANSACTION;
GO

CREATE OR ALTER PROCEDURE mes_exam.RecordProduction
    @WorkOrderId bigint,
    @RequestId uniqueidentifier,
    @AcceptedQuantity int,
    @RejectedQuantity int,
    @Line nvarchar(50),
    @OperatorName nvarchar(100)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    SET @Line = LTRIM(RTRIM(@Line));
    SET @OperatorName = LTRIM(RTRIM(@OperatorName));
    IF @RequestId IS NULL OR @RequestId = '00000000-0000-0000-0000-000000000000'
        THROW 51008, N'报工请求编号不能为空。', 1;

    IF @AcceptedQuantity IS NULL OR @RejectedQuantity IS NULL
        OR @AcceptedQuantity < 0 OR @RejectedQuantity < 0
        OR (@AcceptedQuantity = 0 AND @RejectedQuantity = 0)
        THROW 51001, N'合格数和不合格数均不得小于 0，且至少有一项大于 0。', 1;

    IF NULLIF(@Line, N'') IS NULL OR NULLIF(@OperatorName, N'') IS NULL
        THROW 51002, N'产线和报工人不能为空。', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @Status tinyint, @Planned int, @Completed int, @Rejected int;
        -- 锁定当前工单，保证并发报工使用最新累计数。
        SELECT @Status = Status, @Planned = PlannedQuantity, @Completed = CompletedQuantity,
               @Rejected = RejectedQuantity
        FROM mes_exam.WorkOrder WITH (UPDLOCK, HOLDLOCK)
        WHERE Id = @WorkOrderId;

        IF @Status IS NULL
            THROW 51003, N'工单不存在。', 1;

        IF EXISTS (SELECT 1 FROM mes_exam.ProductionReport WHERE RequestId = @RequestId)
        BEGIN
            IF NOT EXISTS (
                SELECT 1 FROM mes_exam.ProductionReport
                WHERE RequestId = @RequestId AND WorkOrderId = @WorkOrderId
                    AND AcceptedQuantity = @AcceptedQuantity AND RejectedQuantity = @RejectedQuantity
                    AND Line = @Line AND OperatorName = @OperatorName
            )
                THROW 51004, N'报工请求编号已用于其他数据。', 1;

            COMMIT TRANSACTION;
            RETURN;
        END;

        IF @Status NOT IN (0, 1)
            THROW 51005, N'仅发放或生产中的工单可报工。', 1;
        IF @AcceptedQuantity > @Planned - @Completed
            THROW 51006, N'本次合格数加累计完工数不得大于计划数量。', 1;
        IF CONVERT(bigint, @Rejected) + @RejectedQuantity > 2147483647
            THROW 51007, N'累计不合格数量超出范围。', 1;

        DECLARE @Now datetime2(0) = SYSUTCDATETIME();
        DECLARE @Finished bit = CASE WHEN @Completed + @AcceptedQuantity = @Planned THEN 1 ELSE 0 END;

        UPDATE mes_exam.WorkOrder
        SET CompletedQuantity = @Completed + @AcceptedQuantity,
            RejectedQuantity = @Rejected + @RejectedQuantity,
            Status = CASE WHEN @Finished = 1 THEN 2 ELSE 1 END,
            ActualStart = COALESCE(ActualStart, @Now),
            ActualEnd = CASE WHEN @Finished = 1 THEN @Now ELSE NULL END
        WHERE Id = @WorkOrderId;

        INSERT mes_exam.ProductionReport
            (RequestId, WorkOrderId, AcceptedQuantity, RejectedQuantity, Line, OperatorName, ReportedAt)
        VALUES (@RequestId, @WorkOrderId, @AcceptedQuantity, @RejectedQuantity, @Line, @OperatorName, @Now);

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
