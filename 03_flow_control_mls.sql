
USE [DBS_Project];
GO

/*
    SRMS - MLS AND FLOW CONTROL
    Uses existing database roles: Admin, Instructor, TA, Student, GuestRole.
    SESSION_CONTEXT(UserID) must be set only by a trusted authenticated backend.
    Flow_CheckTransfer and Flow_CheckExport are authorization checks; the backend
    must enforce their results before performing transfer/export/print/save/copy.
*/



  -- 1. SECURITY AUDIT LOG
  

IF OBJECT_ID(N'dbo.SECURITY_AUDIT_LOG', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.SECURITY_AUDIT_LOG
    (
        LogID INT IDENTITY(1,1) NOT NULL,
        EventTime DATETIME2(0) NOT NULL
            CONSTRAINT DF_AUDIT_Time DEFAULT (SYSDATETIME()),
        UserID INT NULL,
        Model NVARCHAR(10) NOT NULL,
        Action NVARCHAR(50) NOT NULL,
        UserLevel INT NULL,
        ObjectLevel INT NULL,
        Outcome NVARCHAR(10) NOT NULL,
        Details NVARCHAR(300) NULL,
        CONSTRAINT PK_SECURITY_AUDIT_LOG PRIMARY KEY (LogID)
    );
END;
GO


   --2. HELPER FUNCTIONS
  

CREATE OR ALTER FUNCTION dbo.fn_LevelName (@Level INT)
RETURNS NVARCHAR(20)
AS
BEGIN
    RETURN CASE @Level
        WHEN 1 THEN N'Unclassified'
        WHEN 2 THEN N'Confidential'
        WHEN 3 THEN N'Secret'
        WHEN 4 THEN N'Top Secret'
        ELSE N'Unknown'
    END;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_CurrentClearance()
RETURNS INT
AS
BEGIN
    DECLARE @Clearance INT;

    SELECT @Clearance = ClearanceLevel
    FROM dbo.USERS
    WHERE UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
      AND IsActive = 1;

    RETURN ISNULL(@Clearance, 0);
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_CanRead
(
    @Clearance INT,
    @Classification INT
)
RETURNS BIT
AS
BEGIN
    RETURN CASE
        WHEN @Clearance BETWEEN 1 AND 4
         AND @Classification BETWEEN 1 AND 4
         AND @Clearance >= @Classification
        THEN 1
        ELSE 0
    END;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_CanWrite
(
    @Clearance INT,
    @Classification INT
)
RETURNS BIT
AS
BEGIN
    RETURN CASE
        WHEN @Clearance BETWEEN 1 AND 4
         AND @Classification BETWEEN 1 AND 4
         AND @Clearance <= @Classification
        THEN 1
        ELSE 0
    END;
END;
GO

CREATE OR ALTER FUNCTION dbo.fn_FlowAllowed
(
    @SourceLevel INT,
    @TargetLevel INT
)
RETURNS BIT
AS
BEGIN
    RETURN CASE
        WHEN @SourceLevel BETWEEN 1 AND 4
         AND @TargetLevel BETWEEN 1 AND 4
         AND @TargetLevel >= @SourceLevel
        THEN 1
        ELSE 0
    END;
END;
GO


  -- 3. MINIMUM CLASSIFICATION CONSTRAINTS
  

IF NOT EXISTS
(
    SELECT 1
    FROM sys.check_constraints
    WHERE parent_object_id = OBJECT_ID(N'dbo.GRADES')
      AND name = N'CK_GRADES_MinLevel'
)
BEGIN
    ALTER TABLE dbo.GRADES WITH CHECK
    ADD CONSTRAINT CK_GRADES_MinLevel
    CHECK (ClassificationLevel >= 3);
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.check_constraints
    WHERE parent_object_id = OBJECT_ID(N'dbo.STUDENT')
      AND name = N'CK_STUDENT_MinLevel'
)
BEGIN
    ALTER TABLE dbo.STUDENT WITH CHECK
    ADD CONSTRAINT CK_STUDENT_MinLevel
    CHECK (ClassificationLevel >= 2);
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.check_constraints
    WHERE parent_object_id = OBJECT_ID(N'dbo.INSTRUCTOR')
      AND name = N'CK_INSTRUCTOR_MinLevel'
)
BEGIN
    ALTER TABLE dbo.INSTRUCTOR WITH CHECK
    ADD CONSTRAINT CK_INSTRUCTOR_MinLevel
    CHECK (ClassificationLevel >= 2);
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.check_constraints
    WHERE parent_object_id = OBJECT_ID(N'dbo.ATTENDANCE')
      AND name = N'CK_ATTENDANCE_MinLevel'
)
BEGIN
    ALTER TABLE dbo.ATTENDANCE WITH CHECK
    ADD CONSTRAINT CK_ATTENDANCE_MinLevel
    CHECK (ClassificationLevel >= 3);
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.check_constraints
    WHERE parent_object_id = OBJECT_ID(N'dbo.ENROLLMENTS')
      AND name = N'CK_ENROLLMENTS_MinLevel'
)
BEGIN
    ALTER TABLE dbo.ENROLLMENTS WITH CHECK
    ADD CONSTRAINT CK_ENROLLMENTS_MinLevel
    CHECK (ClassificationLevel >= 2);
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.check_constraints
    WHERE parent_object_id = OBJECT_ID(N'dbo.COURSE')
      AND name = N'CK_COURSE_MinLevel'
)
BEGIN
    ALTER TABLE dbo.COURSE WITH CHECK
    ADD CONSTRAINT CK_COURSE_MinLevel
    CHECK (ClassificationLevel >= 1);
END;
GO


--   4. AUDIT AND MLS CHECK PROCEDURES


CREATE OR ALTER PROCEDURE dbo.usp_Sec_LogEvent
    @Model NVARCHAR(10),
    @Action NVARCHAR(50),
    @Outcome NVARCHAR(10),
    @UserLevel INT = NULL,
    @ObjectLevel INT = NULL,
    @Details NVARCHAR(300) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO dbo.SECURITY_AUDIT_LOG
    (
        UserID,
        Model,
        Action,
        UserLevel,
        ObjectLevel,
        Outcome,
        Details
    )
    VALUES
    (
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID')),
        @Model,
        @Action,
        @UserLevel,
        @ObjectLevel,
        @Outcome,
        @Details
    );
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_MLS_CheckRead
    @ObjectClassification INT,
    @Action NVARCHAR(50) = N'READ'
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Clearance INT = dbo.fn_CurrentClearance();

    IF @Clearance = 0
        THROW 50100, 'MLS: user session is missing or account is inactive.', 1;

    IF @ObjectClassification NOT BETWEEN 1 AND 4
        THROW 50103, 'MLS: invalid object classification.', 1;

    IF dbo.fn_CanRead(@Clearance, @ObjectClassification) = 0
    BEGIN
        DECLARE @Msg NVARCHAR(300) =
            CONCAT(
                N'MLS violation (No Read Up): a ',
                dbo.fn_LevelName(@Clearance),
                N' user cannot read ',
                dbo.fn_LevelName(@ObjectClassification),
                N' data.'
            );

        EXEC dbo.usp_Sec_LogEvent
            @Model = N'MLS',
            @Action = @Action,
            @Outcome = N'BLOCKED',
            @UserLevel = @Clearance,
            @ObjectLevel = @ObjectClassification,
            @Details = @Msg;

        THROW 50101, @Msg, 1;
    END;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_MLS_CheckWrite
    @TargetClassification INT,
    @Action NVARCHAR(50) = N'WRITE'
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    DECLARE @Clearance INT = dbo.fn_CurrentClearance();
    DECLARE @Role NVARCHAR(20);

    IF @Clearance = 0
        THROW 50100, 'MLS: user session is missing or account is inactive.', 1;

    IF @TargetClassification NOT BETWEEN 1 AND 4
        THROW 50104, 'MLS: invalid target classification.', 1;

    SELECT @Role = [Role]
    FROM dbo.USERS
    WHERE UserID = @UserID
      AND IsActive = 1;

    IF @Role = N'Admin'
        RETURN;

    IF dbo.fn_CanWrite(@Clearance, @TargetClassification) = 0
    BEGIN
        DECLARE @Msg NVARCHAR(300) =
            CONCAT(
                N'MLS violation (No Write Down): a ',
                dbo.fn_LevelName(@Clearance),
                N' user cannot write into ',
                dbo.fn_LevelName(@TargetClassification),
                N' data.'
            );

        EXEC dbo.usp_Sec_LogEvent
            @Model = N'MLS',
            @Action = @Action,
            @Outcome = N'BLOCKED',
            @UserLevel = @Clearance,
            @ObjectLevel = @TargetClassification,
            @Details = @Msg;

        THROW 50102, @Msg, 1;
    END;
END;
GO


 --  5. MLS VIEWS
   --These definitions retain the RBAC user and ownership filters.
 
CREATE OR ALTER VIEW dbo.vw_InstructorAssignedGrades
AS
SELECT
    G.GradeID,
    G.StudentID,
    G.CourseID,
    G.GradeValueEncrypted,
    G.DateEntered,
    G.IsPublished,
    G.ClassificationLevel
FROM dbo.GRADES G
INNER JOIN dbo.COURSE_ASSIGNMENTS CA
    ON CA.CourseID = G.CourseID
INNER JOIN dbo.USERS U
    ON U.InstructorID = CA.InstructorID
WHERE U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
  AND U.Role = N'Instructor'
  AND U.IsActive = 1
  AND G.ClassificationLevel <= dbo.fn_CurrentClearance();
GO

CREATE OR ALTER VIEW dbo.vw_AdminGrades
AS
SELECT
    G.GradeID,
    G.StudentID,
    G.CourseID,
    G.GradeValueEncrypted,
    G.DateEntered,
    G.IsPublished,
    G.ClassificationLevel
FROM dbo.GRADES G
INNER JOIN dbo.USERS U
    ON U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
WHERE U.Role = N'Admin'
  AND U.IsActive = 1
  AND G.ClassificationLevel <= dbo.fn_CurrentClearance();
GO

CREATE OR ALTER VIEW dbo.vw_InstructorAssignedAttendance
AS
SELECT
    A.AttendanceID,
    A.StudentID,
    A.CourseID,
    A.Status,
    A.DateRecorded,
    A.ClassificationLevel
FROM dbo.ATTENDANCE A
INNER JOIN dbo.COURSE_ASSIGNMENTS CA
    ON CA.CourseID = A.CourseID
INNER JOIN dbo.USERS U
    ON U.InstructorID = CA.InstructorID
WHERE U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
  AND U.Role = N'Instructor'
  AND U.IsActive = 1
  AND A.ClassificationLevel <= dbo.fn_CurrentClearance();
GO

CREATE OR ALTER VIEW dbo.vw_TAAssignedAttendance
AS
SELECT
    A.AttendanceID,
    A.StudentID,
    A.CourseID,
    C.CourseName,
    A.Status,
    A.DateRecorded
FROM dbo.ATTENDANCE A
INNER JOIN dbo.COURSE_ASSIGNMENTS CA
    ON CA.CourseID = A.CourseID
INNER JOIN dbo.USERS U
    ON U.UserID = CA.TAUserID
INNER JOIN dbo.COURSE C
    ON C.CourseID = A.CourseID
WHERE U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
  AND U.Role = N'TA'
  AND U.IsActive = 1
  AND A.ClassificationLevel <= dbo.fn_CurrentClearance()
  AND C.ClassificationLevel <= dbo.fn_CurrentClearance();
GO

CREATE OR ALTER VIEW dbo.vw_StudentOwnAttendance
AS
SELECT
    A.AttendanceID,
    A.CourseID,
    C.CourseName,
    A.Status,
    A.DateRecorded
FROM dbo.ATTENDANCE A
INNER JOIN dbo.USERS U
    ON U.StudentID = A.StudentID
INNER JOIN dbo.COURSE C
    ON C.CourseID = A.CourseID
WHERE U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
  AND U.Role = N'Student'
  AND U.IsActive = 1
  AND A.ClassificationLevel <= dbo.fn_CurrentClearance()
  AND C.ClassificationLevel <= dbo.fn_CurrentClearance();
GO

CREATE OR ALTER VIEW dbo.vw_StudentOwnProfile
AS
SELECT
    S.StudentID,
    S.FullName,
    S.Email,
    S.Department,
    S.DOB,
    S.ClearanceLevel
FROM dbo.STUDENT S
INNER JOIN dbo.USERS U
    ON U.StudentID = S.StudentID
WHERE U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
  AND U.Role = N'Student'
  AND U.IsActive = 1
  AND S.ClassificationLevel <= dbo.fn_CurrentClearance();
GO

CREATE OR ALTER VIEW dbo.vw_TAAssignedStudents
AS
SELECT
    S.StudentID,
    S.FullName,
    S.Email,
    S.Department,
    C.CourseID,
    C.CourseName
FROM dbo.COURSE_ASSIGNMENTS CA
INNER JOIN dbo.USERS U
    ON U.UserID = CA.TAUserID
INNER JOIN dbo.COURSE C
    ON C.CourseID = CA.CourseID
INNER JOIN dbo.ENROLLMENTS E
    ON E.CourseID = CA.CourseID
INNER JOIN dbo.STUDENT S
    ON S.StudentID = E.StudentID
WHERE U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
  AND U.Role = N'TA'
  AND U.IsActive = 1
  AND S.ClassificationLevel <= dbo.fn_CurrentClearance()
  AND C.ClassificationLevel <= dbo.fn_CurrentClearance()
  AND E.ClassificationLevel <= dbo.fn_CurrentClearance();
GO

GRANT SELECT ON OBJECT::dbo.vw_InstructorAssignedGrades
TO [Instructor];

GRANT SELECT ON OBJECT::dbo.vw_AdminGrades
TO [Admin];

GRANT SELECT ON OBJECT::dbo.vw_InstructorAssignedAttendance
TO [Instructor];

GRANT SELECT ON OBJECT::dbo.vw_TAAssignedAttendance
TO [TA];

GRANT SELECT ON OBJECT::dbo.vw_StudentOwnAttendance
TO [Student];

GRANT SELECT ON OBJECT::dbo.vw_StudentOwnProfile
TO [Student];

GRANT SELECT ON OBJECT::dbo.vw_TAAssignedStudents
TO [TA];

DENY SELECT ON OBJECT::dbo.vw_TAAssignedStudents
TO Student, GuestRole;
GO


--   6. MLS UPDATE AND INSERT PROCEDURES
  

CREATE OR ALTER PROCEDURE dbo.usp_InstructorUpdateGrade
    @GradeID INT,
    @EncryptedGrade VARBINARY(256)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    DECLARE @Class INT;

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'Instructor';

    IF @EncryptedGrade IS NULL
        THROW 50105, 'Encrypted grade cannot be NULL.', 1;

    SELECT @Class = G.ClassificationLevel
    FROM dbo.GRADES G
    INNER JOIN dbo.COURSE_ASSIGNMENTS CA
        ON CA.CourseID = G.CourseID
    INNER JOIN dbo.USERS U
        ON U.InstructorID = CA.InstructorID
    WHERE G.GradeID = @GradeID
      AND U.UserID = @UserID
      AND U.IsActive = 1;

    IF @Class IS NULL
        THROW 50012, 'Grade not found or not assigned to this instructor.', 1;

    EXEC dbo.usp_MLS_CheckRead
        @ObjectClassification = @Class,
        @Action = N'UPDATE GRADE';

    EXEC dbo.usp_MLS_CheckWrite
        @TargetClassification = @Class,
        @Action = N'UPDATE GRADE';

    UPDATE dbo.GRADES
    SET GradeValueEncrypted = @EncryptedGrade
    WHERE GradeID = @GradeID;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_AdminUpdateGrade
    @GradeID INT,
    @EncryptedGrade VARBINARY(256),
    @IsPublished BIT = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Class INT;

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'Admin';

    IF @EncryptedGrade IS NULL
        THROW 50010, 'Encrypted grade cannot be NULL.', 1;

    SELECT @Class = ClassificationLevel
    FROM dbo.GRADES
    WHERE GradeID = @GradeID;

    IF @Class IS NULL
        THROW 50011, 'Grade record was not found.', 1;

    EXEC dbo.usp_MLS_CheckRead
        @ObjectClassification = @Class,
        @Action = N'UPDATE GRADE';

    EXEC dbo.usp_MLS_CheckWrite
        @TargetClassification = @Class,
        @Action = N'UPDATE GRADE';

    UPDATE dbo.GRADES
    SET GradeValueEncrypted = @EncryptedGrade,
        IsPublished = COALESCE(@IsPublished, IsPublished)
    WHERE GradeID = @GradeID;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_InstructorUpdateAttendance
    @AttendanceID INT,
    @Status BIT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    DECLARE @Class INT;

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'Instructor';

    SELECT @Class = A.ClassificationLevel
    FROM dbo.ATTENDANCE A
    INNER JOIN dbo.COURSE_ASSIGNMENTS CA
        ON CA.CourseID = A.CourseID
    INNER JOIN dbo.USERS U
        ON U.InstructorID = CA.InstructorID
    WHERE A.AttendanceID = @AttendanceID
      AND U.UserID = @UserID
      AND U.IsActive = 1;

    IF @Class IS NULL
        THROW 50013, 'Attendance record not found or not assigned to this instructor.', 1;

    EXEC dbo.usp_MLS_CheckRead
        @ObjectClassification = @Class,
        @Action = N'UPDATE ATTENDANCE';

    EXEC dbo.usp_MLS_CheckWrite
        @TargetClassification = @Class,
        @Action = N'UPDATE ATTENDANCE';

    UPDATE dbo.ATTENDANCE
    SET [Status] = @Status
    WHERE AttendanceID = @AttendanceID;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_TAUpdateAttendance
    @AttendanceID INT,
    @Status BIT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    DECLARE @Class INT;

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'TA';

    SELECT @Class = A.ClassificationLevel
    FROM dbo.ATTENDANCE A
    INNER JOIN dbo.COURSE_ASSIGNMENTS CA
        ON CA.CourseID = A.CourseID
    WHERE A.AttendanceID = @AttendanceID
      AND CA.TAUserID = @UserID;

    IF @Class IS NULL
        THROW 50014, 'Attendance record not found or not assigned to this TA.', 1;

    EXEC dbo.usp_MLS_CheckRead
        @ObjectClassification = @Class,
        @Action = N'UPDATE ATTENDANCE';

    EXEC dbo.usp_MLS_CheckWrite
        @TargetClassification = @Class,
        @Action = N'UPDATE ATTENDANCE';

    UPDATE dbo.ATTENDANCE
    SET [Status] = @Status
    WHERE AttendanceID = @AttendanceID;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_InstructorInsertGrade
    @StudentID INT,
    @CourseID INT,
    @EncryptedGrade VARBINARY(256),
    @ClassificationLevel INT = 3
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'Instructor';

    IF @EncryptedGrade IS NULL
        THROW 50113, 'Encrypted grade cannot be NULL.', 1;

    IF @ClassificationLevel NOT BETWEEN 3 AND 4
        THROW 50110, 'Grade classification must be Secret or Top Secret.', 1;

    IF NOT EXISTS
    (
        SELECT 1
        FROM dbo.COURSE_ASSIGNMENTS CA
        INNER JOIN dbo.USERS U
            ON U.InstructorID = CA.InstructorID
        WHERE CA.CourseID = @CourseID
          AND U.UserID = @UserID
          AND U.Role = N'Instructor'
          AND U.IsActive = 1
    )
        THROW 50111, 'Course is not assigned to this instructor.', 1;

    IF NOT EXISTS
    (
        SELECT 1
        FROM dbo.ENROLLMENTS
        WHERE StudentID = @StudentID
          AND CourseID = @CourseID
    )
        THROW 50112, 'Student is not enrolled in this course.', 1;

    EXEC dbo.usp_MLS_CheckWrite
        @TargetClassification = @ClassificationLevel,
        @Action = N'INSERT GRADE';

    INSERT INTO dbo.GRADES
    (
        StudentID,
        CourseID,
        GradeValueEncrypted,
        ClassificationLevel
    )
    VALUES
    (
        @StudentID,
        @CourseID,
        @EncryptedGrade,
        @ClassificationLevel
    );

    SELECT SCOPE_IDENTITY() AS NewGradeID;
END;
GO

GRANT EXECUTE ON OBJECT::dbo.usp_InstructorUpdateGrade
TO [Instructor];

GRANT EXECUTE ON OBJECT::dbo.usp_AdminUpdateGrade
TO [Admin];

GRANT EXECUTE ON OBJECT::dbo.usp_InstructorUpdateAttendance
TO [Instructor];

GRANT EXECUTE ON OBJECT::dbo.usp_TAUpdateAttendance
TO [TA];

GRANT EXECUTE ON OBJECT::dbo.usp_InstructorInsertGrade
TO [Instructor];

DENY EXECUTE ON OBJECT::dbo.usp_InstructorInsertGrade
TO TA, Student, GuestRole;
GO


--   7. FLOW CONTROL


CREATE OR ALTER PROCEDURE dbo.usp_Flow_CheckTransfer
    @SourceType NVARCHAR(20),
    @SourceID INT,
    @TargetType NVARCHAR(20),
    @TargetID INT,
    @Action NVARCHAR(50) = N'TRANSFER'
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserLevel INT = dbo.fn_CurrentClearance();
    DECLARE @SourceLevel INT;
    DECLARE @TargetLevel INT;
    DECLARE @SourceTypeNormalized NVARCHAR(20) = UPPER(LTRIM(RTRIM(@SourceType)));
    DECLARE @TargetTypeNormalized NVARCHAR(20) = UPPER(LTRIM(RTRIM(@TargetType)));

    IF @UserLevel = 0
        THROW 50203, 'Flow Control: user session is missing or inactive.', 1;

    IF @SourceID IS NULL OR @TargetID IS NULL
       OR @SourceTypeNormalized NOT IN
          (N'GRADES', N'ATTENDANCE', N'STUDENT', N'INSTRUCTOR', N'COURSE', N'ENROLLMENTS')
       OR @TargetTypeNormalized NOT IN
          (N'GRADES', N'ATTENDANCE', N'STUDENT', N'INSTRUCTOR', N'COURSE', N'ENROLLMENTS')
    BEGIN
        THROW 50204, 'Flow Control: invalid source or target object.', 1;
    END;

    SELECT @SourceLevel =
        CASE @SourceTypeNormalized
            WHEN N'GRADES' THEN
                (SELECT ClassificationLevel FROM dbo.GRADES WHERE GradeID = @SourceID)
            WHEN N'ATTENDANCE' THEN
                (SELECT ClassificationLevel FROM dbo.ATTENDANCE WHERE AttendanceID = @SourceID)
            WHEN N'STUDENT' THEN
                (SELECT ClassificationLevel FROM dbo.STUDENT WHERE StudentID = @SourceID)
            WHEN N'INSTRUCTOR' THEN
                (SELECT ClassificationLevel FROM dbo.INSTRUCTOR WHERE InstructorID = @SourceID)
            WHEN N'COURSE' THEN
                (SELECT ClassificationLevel FROM dbo.COURSE WHERE CourseID = @SourceID)
            WHEN N'ENROLLMENTS' THEN
                (SELECT ClassificationLevel FROM dbo.ENROLLMENTS WHERE EnrollmentID = @SourceID)
        END;

    SELECT @TargetLevel =
        CASE @TargetTypeNormalized
            WHEN N'GRADES' THEN
                (SELECT ClassificationLevel FROM dbo.GRADES WHERE GradeID = @TargetID)
            WHEN N'ATTENDANCE' THEN
                (SELECT ClassificationLevel FROM dbo.ATTENDANCE WHERE AttendanceID = @TargetID)
            WHEN N'STUDENT' THEN
                (SELECT ClassificationLevel FROM dbo.STUDENT WHERE StudentID = @TargetID)
            WHEN N'INSTRUCTOR' THEN
                (SELECT ClassificationLevel FROM dbo.INSTRUCTOR WHERE InstructorID = @TargetID)
            WHEN N'COURSE' THEN
                (SELECT ClassificationLevel FROM dbo.COURSE WHERE CourseID = @TargetID)
            WHEN N'ENROLLMENTS' THEN
                (SELECT ClassificationLevel FROM dbo.ENROLLMENTS WHERE EnrollmentID = @TargetID)
        END;

    IF @SourceLevel IS NULL OR @TargetLevel IS NULL
        THROW 50204, 'Flow Control: source or target record was not found.', 1;

    EXEC dbo.usp_MLS_CheckRead
        @ObjectClassification = @SourceLevel,
        @Action = @Action;

    IF dbo.fn_FlowAllowed(@SourceLevel, @TargetLevel) = 0
    BEGIN
        DECLARE @Msg NVARCHAR(300) =
            CONCAT(
                N'Flow Control violation: ',
                dbo.fn_LevelName(@SourceLevel),
                N' data cannot flow to ',
                dbo.fn_LevelName(@TargetLevel),
                N' data.'
            );

        EXEC dbo.usp_Sec_LogEvent
            @Model = N'FLOW',
            @Action = @Action,
            @Outcome = N'BLOCKED',
            @UserLevel = @UserLevel,
            @ObjectLevel = @TargetLevel,
            @Details = @Msg;

        THROW 50201, @Msg, 1;
    END;

    EXEC dbo.usp_Sec_LogEvent
        @Model = N'FLOW',
        @Action = @Action,
        @Outcome = N'ALLOWED',
        @UserLevel = @UserLevel,
        @ObjectLevel = @TargetLevel,
        @Details = N'Flow check passed. Backend must perform the transfer only after this result.';

    SELECT
        CAST(1 AS BIT) AS Allowed,
        @SourceLevel AS SourceClassification,
        @TargetLevel AS TargetClassification;
END;
GO

/*
   Export check reads the classification from the database.
   The actual export operation must enforce this check server-side.
*/

CREATE OR ALTER PROCEDURE dbo.usp_Flow_CheckExport
    @ObjectType NVARCHAR(20),
    @RecordID INT,
    @Action NVARCHAR(20) = N'EXPORT'
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserLevel INT = dbo.fn_CurrentClearance();
    DECLARE @DataClassification INT;
    DECLARE @Allowed BIT;
    DECLARE @Reason NVARCHAR(200);
    DECLARE @AuditOutcome NVARCHAR(10);
    DECLARE @ObjectTypeNormalized NVARCHAR(20) = UPPER(LTRIM(RTRIM(@ObjectType)));
    DECLARE @ActionNormalized NVARCHAR(20) = UPPER(LTRIM(RTRIM(@Action)));

    IF @UserLevel = 0
        THROW 50203, 'Flow Control: user session is missing or inactive.', 1;

    IF @RecordID IS NULL
       OR @ObjectTypeNormalized IS NULL
       OR @ObjectTypeNormalized NOT IN
          (N'GRADES', N'ATTENDANCE', N'STUDENT', N'INSTRUCTOR', N'COURSE', N'ENROLLMENTS')
        THROW 50206, 'Flow Control: invalid object type or record ID.', 1;

    IF @ActionNormalized NOT IN (N'EXPORT', N'PRINT', N'SAVE', N'COPY')
        THROW 50205, 'Flow Control: unsupported export action.', 1;

    SELECT @DataClassification =
        CASE @ObjectTypeNormalized
            WHEN N'GRADES' THEN
                (SELECT ClassificationLevel FROM dbo.GRADES WHERE GradeID = @RecordID)
            WHEN N'ATTENDANCE' THEN
                (SELECT ClassificationLevel FROM dbo.ATTENDANCE WHERE AttendanceID = @RecordID)
            WHEN N'STUDENT' THEN
                (SELECT ClassificationLevel FROM dbo.STUDENT WHERE StudentID = @RecordID)
            WHEN N'INSTRUCTOR' THEN
                (SELECT ClassificationLevel FROM dbo.INSTRUCTOR WHERE InstructorID = @RecordID)
            WHEN N'COURSE' THEN
                (SELECT ClassificationLevel FROM dbo.COURSE WHERE CourseID = @RecordID)
            WHEN N'ENROLLMENTS' THEN
                (SELECT ClassificationLevel FROM dbo.ENROLLMENTS WHERE EnrollmentID = @RecordID)
        END;

    IF @DataClassification IS NULL
        THROW 50206, 'Flow Control: record was not found.', 1;

    EXEC dbo.usp_MLS_CheckRead
        @ObjectClassification = @DataClassification,
        @Action = @ActionNormalized;

    SET @Allowed = CASE WHEN @DataClassification < 3 THEN 1 ELSE 0 END;

    SET @Reason =
        CASE
            WHEN @Allowed = 1 THEN N'Allowed.'
            ELSE CONCAT(
                @ActionNormalized,
                N' blocked: ',
                dbo.fn_LevelName(@DataClassification),
                N' data cannot leave the system.'
            )
        END;

    SET @AuditOutcome = CASE WHEN @Allowed = 1 THEN N'ALLOWED' ELSE N'BLOCKED' END;

    EXEC dbo.usp_Sec_LogEvent
        @Model = N'FLOW',
        @Action = @ActionNormalized,
        @Outcome = @AuditOutcome,
        @UserLevel = @UserLevel,
        @ObjectLevel = @DataClassification,
        @Details = @Reason;

    SELECT
        @Allowed AS Allowed,
        @Reason AS Reason,
        @DataClassification AS DataClassification;
END;
GO


  -- 8. PREVENT CLASSIFICATION DOWNGRADE
  

CREATE OR ALTER TRIGGER dbo.trg_GRADES_NoDeclassify
ON dbo.GRADES
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF UPDATE(ClassificationLevel)
       AND EXISTS
       (
           SELECT 1
           FROM inserted I
           INNER JOIN deleted D
               ON D.GradeID = I.GradeID
           WHERE I.ClassificationLevel < D.ClassificationLevel
       )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50202, 'Flow Control violation: grade classification cannot be lowered.', 1;
    END;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_ATTENDANCE_NoDeclassify
ON dbo.ATTENDANCE
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF UPDATE(ClassificationLevel)
       AND EXISTS
       (
           SELECT 1
           FROM inserted I
           INNER JOIN deleted D
               ON D.AttendanceID = I.AttendanceID
           WHERE I.ClassificationLevel < D.ClassificationLevel
       )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50202, 'Flow Control violation: attendance classification cannot be lowered.', 1;
    END;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_STUDENT_NoDeclassify
ON dbo.STUDENT
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF UPDATE(ClassificationLevel)
       AND EXISTS
       (
           SELECT 1
           FROM inserted I
           INNER JOIN deleted D
               ON D.StudentID = I.StudentID
           WHERE I.ClassificationLevel < D.ClassificationLevel
       )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50202, 'Flow Control violation: student classification cannot be lowered.', 1;
    END;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_INSTRUCTOR_NoDeclassify
ON dbo.INSTRUCTOR
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF UPDATE(ClassificationLevel)
       AND EXISTS
       (
           SELECT 1
           FROM inserted I
           INNER JOIN deleted D
               ON D.InstructorID = I.InstructorID
           WHERE I.ClassificationLevel < D.ClassificationLevel
       )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50202, 'Flow Control violation: instructor classification cannot be lowered.', 1;
    END;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_COURSE_NoDeclassify
ON dbo.COURSE
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF UPDATE(ClassificationLevel)
       AND EXISTS
       (
           SELECT 1
           FROM inserted I
           INNER JOIN deleted D
               ON D.CourseID = I.CourseID
           WHERE I.ClassificationLevel < D.ClassificationLevel
       )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50202, 'Flow Control violation: course classification cannot be lowered.', 1;
    END;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_ENROLLMENTS_NoDeclassify
ON dbo.ENROLLMENTS
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF UPDATE(ClassificationLevel)
       AND EXISTS
       (
           SELECT 1
           FROM inserted I
           INNER JOIN deleted D
               ON D.EnrollmentID = I.EnrollmentID
           WHERE I.ClassificationLevel < D.ClassificationLevel
       )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50202, 'Flow Control violation: enrollment classification cannot be lowered.', 1;
    END;
END;
GO


 --  9. FLOW CONTROL PERMISSIONS

GRANT EXECUTE ON OBJECT::dbo.usp_Flow_CheckTransfer
TO [Admin], [Instructor], [TA], [Student];

GRANT EXECUTE ON OBJECT::dbo.usp_Flow_CheckExport
TO [Admin], [Instructor], [TA], [Student];

DENY EXECUTE ON OBJECT::dbo.usp_Flow_CheckTransfer
TO [GuestRole];

DENY EXECUTE ON OBJECT::dbo.usp_Flow_CheckExport
TO [GuestRole];
GO


--   10. OBJECT VERIFICATION


SELECT
    name AS ObjectName,
    type_desc AS ObjectType
FROM sys.objects
WHERE name IN
(
    N'SECURITY_AUDIT_LOG',
    N'fn_LevelName',
    N'fn_CurrentClearance',
    N'fn_CanRead',
    N'fn_CanWrite',
    N'fn_FlowAllowed',
    N'usp_Sec_LogEvent',
    N'usp_MLS_CheckRead',
    N'usp_MLS_CheckWrite',
    N'usp_Flow_CheckTransfer',
    N'usp_Flow_CheckExport',
    N'usp_InstructorInsertGrade',
    N'trg_GRADES_NoDeclassify',
    N'trg_ATTENDANCE_NoDeclassify',
    N'trg_STUDENT_NoDeclassify',
    N'trg_INSTRUCTOR_NoDeclassify',
    N'trg_COURSE_NoDeclassify',
    N'trg_ENROLLMENTS_NoDeclassify',
    N'vw_TAAssignedStudents'
)
ORDER BY type_desc, name;
GO
