
USE DBS_Project;
GO

IF NOT EXISTS (
    SELECT 1
    FROM sys.symmetric_keys
    WHERE name = '##MS_DatabaseMasterKey##'
)
BEGIN
    -- Replace the placeholder password below with your own strong password before running.
    -- Never commit a real key password to a repository.
    CREATE MASTER KEY
        ENCRYPTION BY PASSWORD = 'CHANGE_ME_before_running_this_script';
END;
GO

IF NOT EXISTS (
    SELECT 1
    FROM sys.certificates
    WHERE name = 'SRMS_Cert'
)
BEGIN
    CREATE CERTIFICATE SRMS_Cert
    WITH SUBJECT = 'Student Records Encryption';
END;
GO

IF NOT EXISTS (
    SELECT 1
    FROM sys.symmetric_keys
    WHERE name = 'SRMS_AES_Key'
)
BEGIN
    CREATE SYMMETRIC KEY SRMS_AES_Key
    WITH ALGORITHM = AES_256
    ENCRYPTION BY CERTIFICATE SRMS_Cert;
END;
GO

IF OBJECT_ID('dbo.Student_AES_Test', 'U') IS NULL
BEGIN
    CREATE TABLE dbo.Student_AES_Test
    (
        StudentID INT NOT NULL PRIMARY KEY,
        NationalIDEncrypted VARBINARY(256) NOT NULL,
        CreatedAt DATETIME2 NOT NULL
            CONSTRAINT DF_Student_AES_Test_CreatedAt
            DEFAULT SYSDATETIME(),

        CONSTRAINT FK_Student_AES_Test_STUDENT
            FOREIGN KEY (StudentID)
            REFERENCES dbo.STUDENT(StudentID)
    );
END;
GO

IF OBJECT_ID('dbo.Inference_TestData', 'U') IS NULL
BEGIN
    CREATE TABLE dbo.Inference_TestData
    (
        StudentID INT NOT NULL PRIMARY KEY,
        FullName NVARCHAR(100) NOT NULL,
        Department NVARCHAR(50) NOT NULL,
        GradeValue DECIMAL(5,2) NOT NULL,

        CONSTRAINT CK_Inference_TestData_Grade
            CHECK (GradeValue BETWEEN 0 AND 100)
    );
END;
GO

IF NOT EXISTS (
    SELECT 1
    FROM dbo.Inference_TestData
    WHERE StudentID = 1
)
BEGIN
    INSERT INTO dbo.Inference_TestData
    VALUES (1, N'Test Student 1', N'CS', 80);
END;

IF NOT EXISTS (
    SELECT 1
    FROM dbo.Inference_TestData
    WHERE StudentID = 2
)
BEGIN
    INSERT INTO dbo.Inference_TestData
    VALUES (2, N'Test Student 2', N'CS', 85);
END;

IF NOT EXISTS (
    SELECT 1
    FROM dbo.Inference_TestData
    WHERE StudentID = 3
)
BEGIN
    INSERT INTO dbo.Inference_TestData
    VALUES (3, N'Test Student 3', N'CS', 90);
END;

IF NOT EXISTS (
    SELECT 1
    FROM dbo.Inference_TestData
    WHERE StudentID = 4
)
BEGIN
    INSERT INTO dbo.Inference_TestData
    VALUES (4, N'Test Student 4', N'IT', 75);
END;

IF NOT EXISTS (
    SELECT 1
    FROM dbo.Inference_TestData
    WHERE StudentID = 5
)
BEGIN
    INSERT INTO dbo.Inference_TestData
    VALUES (5, N'Test Student 5', N'IT', 80);
END;
GO

DECLARE @EncryptionStudentID INT;

SELECT TOP (1)
    @EncryptionStudentID = StudentID
FROM dbo.STUDENT
ORDER BY StudentID;

IF @EncryptionStudentID IS NOT NULL
BEGIN
    OPEN SYMMETRIC KEY SRMS_AES_Key
    DECRYPTION BY CERTIFICATE SRMS_Cert;

    IF NOT EXISTS (
        SELECT 1
        FROM dbo.Student_AES_Test
        WHERE StudentID = @EncryptionStudentID
    )
    BEGIN
        INSERT INTO dbo.Student_AES_Test
        (
            StudentID,
            NationalIDEncrypted
        )
        VALUES
        (
            @EncryptionStudentID,
            EncryptByKey(
                Key_GUID('SRMS_AES_Key'),
                CONVERT(NVARCHAR(100), N'TEST-NATIONAL-ID-001')
            )
        );
    END;

    SELECT
        StudentID,
        CASE
            WHEN DecryptByKey(NationalIDEncrypted) IS NOT NULL
                THEN N'Decryption successful'
            ELSE N'Decryption failed'
        END AS EncryptionTestResult
    FROM dbo.Student_AES_Test
    WHERE StudentID = @EncryptionStudentID;

    CLOSE SYMMETRIC KEY SRMS_AES_Key;
END;
GO

CREATE OR ALTER VIEW dbo.vw_Student_Restricted
AS
SELECT
    S.StudentID,
    S.FullName,
    S.Email,
    S.Department
FROM dbo.STUDENT AS S
INNER JOIN dbo.USERS AS U
    ON U.StudentID = S.StudentID
WHERE
    U.UserID = TRY_CONVERT(
        INT,
        SESSION_CONTEXT(N'UserID')
    )
    AND U.Role = N'Student'
    AND U.IsActive = 1;
GO

CREATE OR ALTER VIEW dbo.vw_TA_Restricted
AS
SELECT DISTINCT
    S.StudentID,
    S.FullName,
    S.Department
FROM dbo.STUDENT AS S
INNER JOIN dbo.ENROLLMENTS AS E
    ON E.StudentID = S.StudentID
INNER JOIN dbo.COURSE_ASSIGNMENTS AS CA
    ON CA.CourseID = E.CourseID
INNER JOIN dbo.USERS AS U
    ON U.UserID = CA.TAUserID
WHERE
    U.UserID = TRY_CONVERT(
        INT,
        SESSION_CONTEXT(N'UserID')
    )
    AND U.Role = N'TA'
    AND U.IsActive = 1;
GO

IF OBJECT_ID('dbo.Inference_Query_Audit', 'U') IS NULL
BEGIN
    CREATE TABLE dbo.Inference_Query_Audit
    (
        AuditID BIGINT IDENTITY(1,1) PRIMARY KEY,
        UserID INT NOT NULL,
        Department NVARCHAR(50) NOT NULL,
        QueryDate DATETIME2 NOT NULL
            CONSTRAINT DF_Inference_Query_Audit_QueryDate
            DEFAULT SYSDATETIME(),

        CONSTRAINT FK_Inference_Query_Audit_USERS
            FOREIGN KEY (UserID)
            REFERENCES dbo.USERS(UserID)
    );
END;
GO

IF NOT EXISTS (
    SELECT 1
    FROM sys.indexes
    WHERE object_id = OBJECT_ID('dbo.Inference_Query_Audit')
      AND name = 'UX_Inference_Query_Audit_User_Department'
)
BEGIN
    CREATE UNIQUE INDEX UX_Inference_Query_Audit_User_Department
    ON dbo.Inference_Query_Audit(UserID, Department);
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Inference_DepartmentSummary
    @Department NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @UserID INT;
    DECLARE @CurrentRole NVARCHAR(20);
    DECLARE @StudentCount INT;

    SET @UserID = TRY_CONVERT(
        INT,
        SESSION_CONTEXT(N'UserID')
    );

    SELECT
        @CurrentRole = Role
    FROM dbo.USERS
    WHERE UserID = @UserID
      AND IsActive = 1;

    IF @UserID IS NULL OR @CurrentRole IS NULL
    BEGIN
        THROW 50001,
            'Access denied: Invalid or inactive user session.',
            1;
    END;

    IF @CurrentRole NOT IN
       (N'Admin', N'Instructor', N'TA', N'Student')
    BEGIN
        THROW 50002,
            'Access denied: Role is not permitted.',
            1;
    END;

    IF @Department IS NULL
       OR LTRIM(RTRIM(@Department)) = N''
    BEGIN
        THROW 50003,
            'Department is required.',
            1;
    END;

    SET @Department = LTRIM(RTRIM(@Department));

    SELECT
        @StudentCount = COUNT(*)
    FROM dbo.Inference_TestData
    WHERE Department = @Department;

    IF @StudentCount < 3
    BEGIN
        THROW 50004,
            'Access denied: Minimum query set size is 3 students.',
            1;
    END;

    BEGIN TRY
        BEGIN TRANSACTION;

        IF EXISTS
        (
            SELECT 1
            FROM dbo.Inference_Query_Audit
                WITH (UPDLOCK, HOLDLOCK)
            WHERE UserID = @UserID
              AND Department = @Department
        )
        BEGIN
            THROW 50005,
                'Access denied: This department has already been queried by this user.',
                1;
        END;

        INSERT INTO dbo.Inference_Query_Audit
        (
            UserID,
            Department
        )
        VALUES
        (
            @UserID,
            @Department
        );

        COMMIT TRANSACTION;

        SELECT
            Department,
            COUNT(*) AS StudentCount,
            AVG(GradeValue) AS AverageGrade
        FROM dbo.Inference_TestData
        WHERE Department = @Department
        GROUP BY Department;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;

        THROW;
    END CATCH;
END;
GO

GRANT SELECT
ON dbo.vw_Student_Restricted
TO [Student];

GRANT SELECT
ON dbo.vw_TA_Restricted
TO [TA];

GRANT EXECUTE
ON dbo.usp_Inference_DepartmentSummary
TO [Admin];

GRANT EXECUTE
ON dbo.usp_Inference_DepartmentSummary
TO [Instructor];

GRANT EXECUTE
ON dbo.usp_Inference_DepartmentSummary
TO [TA];

GRANT EXECUTE
ON dbo.usp_Inference_DepartmentSummary
TO [Student];
GO

DENY SELECT
ON dbo.Inference_TestData
TO [Admin], [Instructor], [TA], [Student], [GuestRole];
GO

SELECT
    StudentID,
    FullName,
    Department,
    GradeValue
FROM dbo.Inference_TestData
ORDER BY StudentID;
GO

SELECT
    name,
    type_desc
FROM sys.objects
WHERE name IN
(
    'Student_AES_Test',
    'Inference_TestData',
    'Inference_Query_Audit',
    'vw_Student_Restricted',
    'vw_TA_Restricted',
    'usp_Inference_DepartmentSummary'
)
ORDER BY name;
GO

SELECT
    USER_NAME(grantee_principal_id) AS DatabaseRole,
    OBJECT_NAME(major_id) AS ObjectName,
    permission_name,
    state_desc
FROM sys.database_permissions
WHERE major_id IN
(
    OBJECT_ID('dbo.vw_Student_Restricted'),
    OBJECT_ID('dbo.vw_TA_Restricted'),
    OBJECT_ID('dbo.usp_Inference_DepartmentSummary'),
    OBJECT_ID('dbo.Inference_TestData')
)
ORDER BY ObjectName, DatabaseRole;
GO
