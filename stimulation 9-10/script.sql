USE AdventureWorks2022;
GO

/* =========================================================
   1. SCHEMA
========================================================= */
IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'SalesOpsSim')
EXEC('CREATE SCHEMA SalesOpsSim');
GO


/* =========================================================
   2. TABLES
========================================================= */

IF OBJECT_ID('SalesOpsSim.OrderReviewQueue','U') IS NOT NULL DROP TABLE SalesOpsSim.OrderReviewQueue;
IF OBJECT_ID('SalesOpsSim.EmployeeOrderLoad','U') IS NOT NULL DROP TABLE SalesOpsSim.EmployeeOrderLoad;
IF OBJECT_ID('SalesOpsSim.OrderRiskLog','U') IS NOT NULL DROP TABLE SalesOpsSim.OrderRiskLog;
GO

CREATE TABLE SalesOpsSim.OrderReviewQueue (
    ReviewID INT IDENTITY PRIMARY KEY,
    SalesOrderID INT NOT NULL,
    EmployeeID INT NOT NULL,
    OrderDate DATE NOT NULL,
    TotalDue DECIMAL(18,2) NOT NULL,
    Freight DECIMAL(18,2) NULL,
    Status VARCHAR(50) NOT NULL,
    CreatedDate DATETIME DEFAULT GETDATE()
);

CREATE TABLE SalesOpsSim.EmployeeOrderLoad (
    EmployeeID INT PRIMARY KEY,
    TotalOrders INT NOT NULL,
    TotalRevenue DECIMAL(18,2) NOT NULL,
    AvgLoadFactor DECIMAL(18,4) NULL,
    LastUpdated DATETIME DEFAULT GETDATE()
);

CREATE TABLE SalesOpsSim.OrderRiskLog (
    RiskLogID INT IDENTITY PRIMARY KEY,
    SalesOrderID INT NOT NULL,
    EmployeeID INT NOT NULL,
    LoadFactor DECIMAL(18,4) NULL,
    DaysOutstanding INT NOT NULL,
    RiskScore DECIMAL(18,4) NULL,
    EvaluationDate DATETIME DEFAULT GETDATE(),
    DataQualityFlag VARCHAR(50) NOT NULL
);
GO


/* =========================================================
   3. LOAD DATA
========================================================= */

INSERT INTO SalesOpsSim.OrderReviewQueue
(SalesOrderID, EmployeeID, OrderDate, TotalDue, Freight, Status)
SELECT 
    SalesOrderID,
    SalesPersonID,
    OrderDate,
    TotalDue,
    Freight,
    Status
FROM Sales.SalesOrderHeader
WHERE SalesPersonID IS NOT NULL;
GO


/* =========================================================
   4. LEGACY CURSOR VERSION
========================================================= */

DECLARE @EmployeeID INT;

DECLARE emp_cursor CURSOR FOR
SELECT DISTINCT EmployeeID FROM SalesOpsSim.OrderReviewQueue;

OPEN emp_cursor;
FETCH NEXT FROM emp_cursor INTO @EmployeeID;

WHILE @@FETCH_STATUS = 0
BEGIN

    DECLARE @SalesOrderID INT,
            @OrderDate DATE,
            @TotalDue DECIMAL(18,2),
            @Freight DECIMAL(18,2),
            @LoadFactor DECIMAL(18,4),
            @Days INT,
            @Risk DECIMAL(18,4),
            @Flag VARCHAR(50);

    DECLARE order_cursor CURSOR FOR
    SELECT SalesOrderID, OrderDate, TotalDue, Freight
    FROM SalesOpsSim.OrderReviewQueue
    WHERE EmployeeID = @EmployeeID;

    OPEN order_cursor;
    FETCH NEXT FROM order_cursor INTO @SalesOrderID, @OrderDate, @TotalDue, @Freight;

    WHILE @@FETCH_STATUS = 0
    BEGIN

        IF @Freight IS NULL
        BEGIN
            SET @Flag = 'MISSING_DATA';
            SET @LoadFactor = NULL;
            SET @Risk = NULL;
        END
        ELSE IF @Freight = 0
        BEGIN
            SET @Flag = 'DIVISION_ERROR';
            SET @LoadFactor = NULL;
            SET @Risk = NULL;
        END
        ELSE
        BEGIN
            SET @LoadFactor = @TotalDue / @Freight;
            SET @Flag = 'VALID';
        END

        SET @Days = DATEDIFF(DAY, @OrderDate, GETDATE());

        IF @Flag = 'VALID'
            SET @Risk = @LoadFactor * @Days;

        INSERT INTO SalesOpsSim.OrderRiskLog
        (SalesOrderID, EmployeeID, LoadFactor, DaysOutstanding, RiskScore, DataQualityFlag)
        VALUES
        (@SalesOrderID, @EmployeeID, @LoadFactor, @Days, @Risk, @Flag);

        FETCH NEXT FROM order_cursor INTO @SalesOrderID, @OrderDate, @TotalDue, @Freight;
    END

    CLOSE order_cursor;
    DEALLOCATE order_cursor;

    FETCH NEXT FROM emp_cursor INTO @EmployeeID;
END

CLOSE emp_cursor;
DEALLOCATE emp_cursor;
GO


/* =========================================================
   5. MODERN SET-BASED VERSION
========================================================= */

INSERT INTO SalesOpsSim.OrderRiskLog
(SalesOrderID, EmployeeID, LoadFactor, DaysOutstanding, RiskScore, DataQualityFlag)
SELECT
    SalesOrderID,
    EmployeeID,

    CASE 
        WHEN Freight IS NULL OR Freight = 0 THEN NULL
        ELSE TotalDue / Freight
    END AS LoadFactor,

    DATEDIFF(DAY, OrderDate, GETDATE()) AS DaysOutstanding,

    CASE 
        WHEN Freight IS NULL OR Freight = 0 THEN NULL
        ELSE (TotalDue / Freight) * DATEDIFF(DAY, OrderDate, GETDATE())
    END AS RiskScore,

    CASE
        WHEN Freight IS NULL THEN 'MISSING_DATA'
        WHEN Freight = 0 THEN 'DIVISION_ERROR'
        ELSE 'VALID'
    END AS DataQualityFlag

FROM SalesOpsSim.OrderReviewQueue;
GO


/* =========================================================
   6. INDEXES
========================================================= */

CREATE NONCLUSTERED INDEX IX_Order_Employee
ON SalesOpsSim.OrderReviewQueue(EmployeeID, SalesOrderID);

CREATE NONCLUSTERED INDEX IX_Order_Covering
ON SalesOpsSim.OrderReviewQueue(SalesOrderID)
INCLUDE (TotalDue, Freight, OrderDate);

CREATE NONCLUSTERED INDEX IX_Order_Filtered
ON SalesOpsSim.OrderReviewQueue(Freight)
WHERE Freight IS NOT NULL AND Freight > 0;
GO


/* =========================================================
   7. TEST QUERIES
========================================================= */

SET STATISTICS IO ON;
SET STATISTICS TIME ON;
GO

SELECT COUNT(*) AS TotalOrders FROM SalesOpsSim.OrderReviewQueue;
SELECT COUNT(*) AS TotalRiskLogs FROM SalesOpsSim.OrderRiskLog;
GO

SELECT TOP 10 * FROM SalesOpsSim.OrderRiskLog;
GO