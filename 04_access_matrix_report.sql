
USE [DBS_Project];
GO

SET NOCOUNT ON;

IF OBJECT_ID(N'dbo.usp_MLS_CheckRead', N'P') IS NULL
    THROW 50001, 'Run 03_flow_control_mls.sql first.', 1;

IF OBJECT_ID(N'dbo.usp_MLS_CheckWrite', N'P') IS NULL
    THROW 50002, 'usp_MLS_CheckWrite was not found.', 1;

IF OBJECT_ID(N'dbo.usp_Flow_CheckTransfer', N'P') IS NULL
    THROW 50003, 'usp_Flow_CheckTransfer was not found.', 1;

IF OBJECT_ID(N'dbo.fn_LevelName', N'FN') IS NULL
    THROW 50004, 'fn_LevelName was not found.', 1;

IF OBJECT_ID(N'dbo.fn_CanWrite', N'FN') IS NULL
    THROW 50005, 'fn_CanWrite was not found.', 1;
GO

IF OBJECT_ID(N'tempdb..#Subjects') IS NOT NULL DROP TABLE #Subjects;
IF OBJECT_ID(N'tempdb..#Objects') IS NOT NULL DROP TABLE #Objects;
IF OBJECT_ID(N'tempdb..#Report') IS NOT NULL DROP TABLE #Report;

CREATE TABLE #Subjects
(
    SubjectID INT IDENTITY(1,1),
    RoleName NVARCHAR(20),
    Clearance INT,
    UserID INT
);

CREATE TABLE #Objects
(
    ObjectID INT IDENTITY(1,1),
    ObjectName NVARCHAR(30),
    RecordID INT NULL,
    Classification INT,
    TargetCourseID INT NULL
);

CREATE TABLE #Report
(
    Seq INT IDENTITY(1,1),
    Subject NVARCHAR(20),
    Clearance NVARCHAR(50),
    Object NVARCHAR(30),
    Classification NVARCHAR(100),
    [Rule] NVARCHAR(30),
    Attempt NVARCHAR(150),
    Result NVARCHAR(10),
    Why NVARCHAR(500)
);
GO

DECLARE @DemoUsers TABLE
(
    UsernameHash VARBINARY(32)
);

INSERT INTO @DemoUsers (UsernameHash)
VALUES
    (HASHBYTES('SHA2_256', N'mlsdemo_admin')),
    (HASHBYTES('SHA2_256', N'mlsdemo_instructor')),
    (HASHBYTES('SHA2_256', N'mlsdemo_ta')),
    (HASHBYTES('SHA2_256', N'mlsdemo_student')),
    (HASHBYTES('SHA2_256', N'mlsdemo_guest'));

DELETE FROM dbo.SECURITY_AUDIT_LOG
WHERE UserID IN
(
    SELECT UserID
    FROM dbo.USERS
    WHERE UsernameLookupHash IN
    (
        SELECT UsernameHash FROM @DemoUsers
    )
);

DELETE FROM dbo.USERS
WHERE UsernameLookupHash IN
(
    SELECT UsernameHash FROM @DemoUsers
);
GO

DECLARE @DemoUsers TABLE
(
    UsernameHash VARBINARY(32)
);

INSERT INTO @DemoUsers (UsernameHash)
VALUES
    (HASHBYTES('SHA2_256', N'mlsdemo_admin')),
    (HASHBYTES('SHA2_256', N'mlsdemo_instructor')),
    (HASHBYTES('SHA2_256', N'mlsdemo_ta')),
    (HASHBYTES('SHA2_256', N'mlsdemo_student')),
    (HASHBYTES('SHA2_256', N'mlsdemo_guest'));

BEGIN TRY

    INSERT dbo.USERS
    (
        UsernameEncrypted,
        UsernameLookupHash,
        PasswordHash,
        PasswordSalt,
        [Role],
        ClearanceLevel
    )
    OUTPUT
        inserted.[Role],
        inserted.ClearanceLevel,
        inserted.UserID
    INTO #Subjects (RoleName, Clearance, UserID)
    VALUES
        (0x01, HASHBYTES('SHA2_256', N'mlsdemo_admin'),      0x01, 0x01, N'Admin',      4),
        (0x01, HASHBYTES('SHA2_256', N'mlsdemo_instructor'), 0x01, 0x01, N'Instructor', 3),
        (0x01, HASHBYTES('SHA2_256', N'mlsdemo_ta'),         0x01, 0x01, N'TA',         3),
        (0x01, HASHBYTES('SHA2_256', N'mlsdemo_student'),    0x01, 0x01, N'Student',    2),
        (0x01, HASHBYTES('SHA2_256', N'mlsdemo_guest'),      0x01, 0x01, N'Guest',      1);

    DECLARE @PublicCourseID INT;

    SELECT TOP (1)
        @PublicCourseID = CourseID
    FROM dbo.COURSE
    WHERE ClassificationLevel = 1
    ORDER BY CourseID;

    INSERT INTO #Objects
    (
        ObjectName,
        RecordID,
        Classification,
        TargetCourseID
    )
    VALUES
        (N'GRADES', NULL, 3, @PublicCourseID),
        (N'ATTENDANCE', NULL, 3, @PublicCourseID),
        (N'STUDENT', NULL, 2, @PublicCourseID),
        (N'INSTRUCTOR', NULL, 2, @PublicCourseID),
        (N'ENROLLMENTS', NULL, 2, @PublicCourseID),
        (N'COURSE', NULL, 1, @PublicCourseID);

    UPDATE O
    SET
        RecordID = X.RecordID,
        Classification = X.Classification
    FROM #Objects O
    INNER JOIN
    (
        SELECT N'GRADES' AS ObjectName, GradeID AS RecordID, ClassificationLevel AS Classification
        FROM dbo.GRADES
        WHERE GradeID = (SELECT MIN(GradeID) FROM dbo.GRADES)

        UNION ALL

        SELECT N'ATTENDANCE', AttendanceID, ClassificationLevel
        FROM dbo.ATTENDANCE
        WHERE AttendanceID = (SELECT MIN(AttendanceID) FROM dbo.ATTENDANCE)

        UNION ALL

        SELECT N'STUDENT', StudentID, ClassificationLevel
        FROM dbo.STUDENT
        WHERE StudentID = (SELECT MIN(StudentID) FROM dbo.STUDENT)

        UNION ALL

        SELECT N'INSTRUCTOR', InstructorID, ClassificationLevel
        FROM dbo.INSTRUCTOR
        WHERE InstructorID = (SELECT MIN(InstructorID) FROM dbo.INSTRUCTOR)

        UNION ALL

        SELECT N'ENROLLMENTS', EnrollmentID, ClassificationLevel
        FROM dbo.ENROLLMENTS
        WHERE EnrollmentID = (SELECT MIN(EnrollmentID) FROM dbo.ENROLLMENTS)

        UNION ALL

        SELECT N'COURSE', CourseID, ClassificationLevel
        FROM dbo.COURSE
        WHERE CourseID = (SELECT MIN(CourseID) FROM dbo.COURSE)
    ) X
        ON X.ObjectName = O.ObjectName;

    DECLARE
        @Role NVARCHAR(20),
        @Clr INT,
        @UserID INT,
        @Obj NVARCHAR(30),
        @RecordID INT,
        @Class INT,
        @TargetCourseID INT,
        @r INT,
        @RuleName NVARCHAR(20),
        @Attempt NVARCHAR(100),
        @Result NVARCHAR(10),
        @Why NVARCHAR(400);

    DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
        SELECT
            S.RoleName,
            S.Clearance,
            S.UserID,
            O.ObjectName,
            O.RecordID,
            O.Classification,
            O.TargetCourseID
        FROM #Subjects S
        CROSS JOIN #Objects O
        ORDER BY S.SubjectID, O.ObjectID;

    OPEN cur;

    FETCH NEXT FROM cur
    INTO @Role, @Clr, @UserID, @Obj, @RecordID, @Class, @TargetCourseID;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        EXEC sys.sp_set_session_context
            @key = N'UserID',
            @value = @UserID;

        SET @r = 1;

        WHILE @r <= 3
        BEGIN
            SET @RuleName =
                CASE @r
                    WHEN 1 THEN N'No Read Up'
                    WHEN 2 THEN N'No Write Down'
                    ELSE N'No Down Flow'
                END;

            SET @Attempt =
                CASE @r
                    WHEN 1 THEN CONCAT(N'READ ', @Obj)
                    WHEN 2 THEN CONCAT(N'WRITE ', @Obj)
                    ELSE CONCAT(N'COPY ', @Obj, N' to public COURSE')
                END;

            SET @Result = N'ACCEPTED';
            SET @Why = NULL;

            IF @RecordID IS NULL
            BEGIN
                SET @Result = N'SKIPPED';
                SET @Why = CONCAT(N'No test record exists in ', @Obj, N'.');
            END
            ELSE IF @r = 3 AND @TargetCourseID IS NULL
            BEGIN
                SET @Result = N'SKIPPED';
                SET @Why = N'No public COURSE record with ClassificationLevel = 1 exists.';
            END
            ELSE
            BEGIN
                BEGIN TRY

                    IF @r = 1
                    BEGIN
                        EXEC dbo.usp_MLS_CheckRead
                            @ObjectClassification = @Class,
                            @Action = @Attempt;
                    END
                    ELSE IF @r = 2
                    BEGIN
                        EXEC dbo.usp_MLS_CheckWrite
                            @TargetClassification = @Class,
                            @Action = @Attempt;
                    END
                    ELSE
                    BEGIN
                        EXEC dbo.usp_Flow_CheckTransfer
                            @SourceType = @Obj,
                            @SourceID = @RecordID,
                            @TargetType = N'COURSE',
                            @TargetID = @TargetCourseID,
                            @Action = N'ACCESS MATRIX FLOW TEST';
                    END

                END TRY
                BEGIN CATCH
                    SET @Result = N'BLOCKED';
                    SET @Why = ERROR_MESSAGE();
                END CATCH;
            END;

            IF @Result = N'ACCEPTED'
            BEGIN
                SET @Why =
                    CASE @r
                        WHEN 1 THEN
                            CONCAT(
                                N'Clearance ',
                                dbo.fn_LevelName(@Clr),
                                N' (',
                                @Clr,
                                N') is >= classification ',
                                dbo.fn_LevelName(@Class),
                                N' (',
                                @Class,
                                N').'
                            )

                        WHEN 2 THEN
                            CASE
                                WHEN @Role = N'Admin'
                                    THEN N'Admin is treated as a trusted subject by the configured MLS policy.'
                                WHEN @Clr = @Class
                                    THEN CONCAT(N'Same level: ', @Clr, N'.')
                                ELSE
                                    CONCAT(
                                        N'Clearance ',
                                        @Clr,
                                        N' <= target classification ',
                                        @Class,
                                        N': writing up is allowed by MLS.'
                                    )
                            END

                        ELSE
                            CONCAT(
                                N'Flow from source level ',
                                @Class,
                                N' to public COURSE was accepted by the flow procedure.'
                            )
                    END;
            END;

            INSERT INTO #Report
            (
                Subject,
                Clearance,
                Object,
                Classification,
                [Rule],
                Attempt,
                Result,
                Why
            )
            VALUES
            (
                @Role,
                CONCAT(@Clr, N' - ', dbo.fn_LevelName(@Clr)),
                @Obj,
                CASE
                    WHEN @RecordID IS NULL
                        THEN CONCAT(@Class, N' - ', dbo.fn_LevelName(@Class), N' (default; no record)')
                    ELSE CONCAT(@Class, N' - ', dbo.fn_LevelName(@Class))
                END,
                @RuleName,
                @Attempt,
                @Result,
                @Why
            );

            SET @r += 1;
        END;

        FETCH NEXT FROM cur
        INTO @Role, @Clr, @UserID, @Obj, @RecordID, @Class, @TargetCourseID;
    END;

    CLOSE cur;
    DEALLOCATE cur;

    EXEC sys.sp_set_session_context
        @key = N'UserID',
        @value = NULL;

    DELETE FROM dbo.SECURITY_AUDIT_LOG
    WHERE UserID IN
    (
        SELECT UserID
        FROM dbo.USERS
        WHERE UsernameLookupHash IN
        (
            SELECT UsernameHash FROM @DemoUsers
        )
    );

    DELETE FROM dbo.USERS
    WHERE UsernameLookupHash IN
    (
        SELECT UsernameHash FROM @DemoUsers
    );

END TRY
BEGIN CATCH

    IF CURSOR_STATUS('local', 'cur') >= 0
        CLOSE cur;

    IF CURSOR_STATUS('local', 'cur') > -3
        DEALLOCATE cur;

    EXEC sys.sp_set_session_context
        @key = N'UserID',
        @value = NULL;

    DELETE FROM dbo.SECURITY_AUDIT_LOG
    WHERE UserID IN
    (
        SELECT UserID
        FROM dbo.USERS
        WHERE UsernameLookupHash IN
        (
            SELECT UsernameHash FROM @DemoUsers
        )
    );

    DELETE FROM dbo.USERS
    WHERE UsernameLookupHash IN
    (
        SELECT UsernameHash FROM @DemoUsers
    );

    THROW;

END CATCH;
GO

SELECT
    Subject,
    Clearance,
    Object,
    Classification,
    MAX(CASE WHEN [Rule] = N'No Read Up' THEN Result END) AS [No Read Up],
    MAX(CASE WHEN [Rule] = N'No Write Down' THEN Result END) AS [No Write Down],
    MAX(CASE WHEN [Rule] = N'No Down Flow' THEN Result END) AS [No Down Flow]
FROM #Report
GROUP BY
    Subject,
    Clearance,
    Object,
    Classification
ORDER BY
    MIN(Seq);

SELECT
    Subject,
    Clearance,
    Object,
    Classification,
    [Rule],
    Attempt,
    Result,
    Why
FROM #Report
ORDER BY Seq;
GO

USE DBS_Project;
GO

SELECT
    TABLE_NAME,
    COLUMN_NAME,
    COLUMNPROPERTY(
        OBJECT_ID(TABLE_SCHEMA + '.' + TABLE_NAME),
        COLUMN_NAME,
        'IsIdentity'
    ) AS IsIdentity
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_NAME IN
(
    'STUDENT',
    'INSTRUCTOR',
    'COURSE',
    'ENROLLMENTS',
    'GRADES',
    'ATTENDANCE'
)
AND COLUMN_NAME IN
(
    'StudentID',
    'InstructorID',
    'CourseID',
    'EnrollmentID',
    'GradeID',
    'AttendanceID'
)
ORDER BY TABLE_NAME;

SELECT
    OBJECT_NAME(parent_object_id) AS TableName,
    name AS ForeignKeyName
FROM sys.foreign_keys
WHERE OBJECT_NAME(parent_object_id) IN
(
    'STUDENT',
    'INSTRUCTOR',
    'COURSE',
    'ENROLLMENTS',
    'GRADES',
    'ATTENDANCE'
)
ORDER BY TableName;