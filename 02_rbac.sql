-- RBAC - DATABASE ROLES

USE DBS_Project;
GO

IF DATABASE_PRINCIPAL_ID('Admin') IS NULL
    CREATE ROLE [Admin] AUTHORIZATION [dbo];
GO

IF DATABASE_PRINCIPAL_ID('Instructor') IS NULL
    CREATE ROLE [Instructor] AUTHORIZATION [dbo];
GO

IF DATABASE_PRINCIPAL_ID('TA') IS NULL
    CREATE ROLE [TA] AUTHORIZATION [dbo];
GO

IF DATABASE_PRINCIPAL_ID('Student') IS NULL
    CREATE ROLE [Student] AUTHORIZATION [dbo];
GO

IF DATABASE_PRINCIPAL_ID('GuestRole') IS NULL
    CREATE ROLE [GuestRole] AUTHORIZATION [dbo];
GO

SELECT
    name AS RoleName,
    type_desc AS PrincipalType
FROM sys.database_principals
WHERE name IN
    ('Admin', 'Instructor', 'TA', 'Student', 'GuestRole')
ORDER BY name;
GO

------------------------------------------------------------------------
-- PUBLIC COURSES VIEW

CREATE OR ALTER VIEW dbo.vw_PublicCourses
AS
SELECT
    CourseID,
    CourseName,
    Description,
    PublicInfo
FROM dbo.COURSE
WHERE ClassificationLevel = 1;
GO

GRANT SELECT ON dbo.vw_PublicCourses TO [Admin];
GRANT SELECT ON dbo.vw_PublicCourses TO [Instructor];
GRANT SELECT ON dbo.vw_PublicCourses TO [TA];
GRANT SELECT ON dbo.vw_PublicCourses TO [Student];
GRANT SELECT ON dbo.vw_PublicCourses TO [GuestRole];
GO

SELECT * FROM dbo.vw_PublicCourses;
GO

------------------------------------------------------------------------
-- RESTRICTED VIEWS

USE DBS_Project;
GO

CREATE OR ALTER VIEW dbo.vw_StudentOwnAttendance
AS
SELECT
    A.AttendanceID,
    A.CourseID,
    C.CourseName,
    A.Status,
    A.DateRecorded
FROM dbo.ATTENDANCE AS A
INNER JOIN dbo.USERS AS U
    ON U.StudentID = A.StudentID
INNER JOIN dbo.COURSE AS C
    ON C.CourseID = A.CourseID
WHERE
    U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
    AND U.Role = N'Student'
    AND U.IsActive = 1;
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
FROM dbo.ATTENDANCE AS A
INNER JOIN dbo.COURSE_ASSIGNMENTS AS CA
    ON CA.CourseID = A.CourseID
INNER JOIN dbo.USERS AS U
    ON U.UserID = CA.TAUserID
INNER JOIN dbo.COURSE AS C
    ON C.CourseID = A.CourseID
WHERE
    U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
    AND U.Role = N'TA'
    AND U.IsActive = 1;
GO

SELECT name AS ViewName
FROM sys.views
WHERE name IN
(
    'vw_StudentOwnAttendance',
    'vw_TAAssignedAttendance'
);
GO

------------------------------------------------------------------------
-- STUDENT AND TA ATTENDANCE PERMISSIONS

GRANT SELECT
ON dbo.vw_StudentOwnAttendance
TO [Student];
GO

GRANT SELECT
ON dbo.vw_TAAssignedAttendance
TO [TA];
GO

SELECT
    dp.name AS RoleName,
    OBJECT_NAME(p.major_id) AS ObjectName,
    p.permission_name,
    p.state_desc
FROM sys.database_permissions AS p
JOIN sys.database_principals AS dp
    ON p.grantee_principal_id = dp.principal_id
WHERE dp.name IN ('Student', 'TA')
  AND p.major_id IN
  (
      OBJECT_ID('dbo.vw_StudentOwnAttendance'),
      OBJECT_ID('dbo.vw_TAAssignedAttendance')
  )
ORDER BY dp.name;
GO

------------------------------------------------------------------------
-- GET CURRENT USER

CREATE OR ALTER PROCEDURE dbo.usp_GetCurrentUser
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT;

    SET @UserID =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    IF @UserID IS NULL
    BEGIN
        THROW 50001, 'User identity is missing.', 1;
    END;

    IF NOT EXISTS
    (
        SELECT 1
        FROM dbo.USERS
        WHERE UserID = @UserID
          AND IsActive = 1
    )
    BEGIN
        THROW 50002, 'User does not exist or is inactive.', 1;
    END;

    SELECT
        UserID,
        Role,
        ClearanceLevel,
        StudentID,
        InstructorID
    FROM dbo.USERS
    WHERE UserID = @UserID
      AND IsActive = 1;
END;
GO

SELECT
    name AS ProcedureName,
    type_desc AS ObjectType
FROM sys.objects
WHERE object_id = OBJECT_ID('dbo.usp_GetCurrentUser');
GO

------------------------------------------------------------------------
-- REQUIRE ROLE

CREATE OR ALTER PROCEDURE dbo.usp_RequireRole
    @RequiredRole NVARCHAR(20)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT;

    SET @UserID =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    IF @UserID IS NULL
    BEGIN
        THROW 50003, 'User identity is missing.', 1;
    END;

    IF NOT EXISTS
    (
        SELECT 1
        FROM dbo.USERS
        WHERE UserID = @UserID
          AND Role = @RequiredRole
          AND IsActive = 1
    )
    BEGIN
        THROW 50004, 'Access denied: insufficient permissions.', 1;
    END;
END;
GO

SELECT
    name AS ProcedureName,
    type_desc AS ObjectType
FROM sys.objects
WHERE object_id = OBJECT_ID('dbo.usp_RequireRole');
GO

------------------------------------------------------------------------
-- ADMIN USERS VIEW

CREATE OR ALTER VIEW dbo.vw_AdminUsers
AS
SELECT
    UserID,
    Role,
    ClearanceLevel,
    StudentID,
    InstructorID,
    IsActive
FROM dbo.USERS;
GO

GRANT SELECT ON dbo.vw_AdminUsers TO [Admin];
GO

------------------------------------------------------------------------
-- ADMIN TOGGLE USER

CREATE OR ALTER PROCEDURE dbo.usp_AdminToggleUser
    @TargetUserID INT,
    @IsActive BIT
AS
BEGIN
    SET NOCOUNT ON;

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'Admin';

    IF NOT EXISTS
    (
        SELECT 1
        FROM dbo.USERS
        WHERE UserID = @TargetUserID
    )
    BEGIN
        THROW 50010, 'User does not exist.', 1;
    END;

    UPDATE dbo.USERS
    SET IsActive = @IsActive
    WHERE UserID = @TargetUserID;
END;
GO

GRANT EXECUTE ON dbo.usp_AdminToggleUser TO [Admin];
GO

------------------------------------------------------------------------
-- INSTRUCTOR OWN PROFILE

CREATE OR ALTER VIEW dbo.vw_InstructorOwnProfile
AS
SELECT
    I.InstructorID,
    I.FullName,
    I.Email,
    I.ClearanceLevel,
    I.ClassificationLevel
FROM dbo.INSTRUCTOR I
INNER JOIN dbo.USERS U
    ON U.InstructorID = I.InstructorID
WHERE
    U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
    AND U.Role = N'Instructor'
    AND U.IsActive = 1;
GO

GRANT SELECT ON dbo.vw_InstructorOwnProfile TO [Instructor];
GO

------------------------------------------------------------------------
-- INSTRUCTOR UPDATE OWN PROFILE

CREATE OR ALTER PROCEDURE dbo.usp_InstructorUpdateOwnProfile
    @FullName NVARCHAR(255),
    @Email NVARCHAR(255)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'Instructor';

    UPDATE I
    SET
        I.FullName = @FullName,
        I.Email = @Email
    FROM dbo.INSTRUCTOR I
    INNER JOIN dbo.USERS U
        ON U.InstructorID = I.InstructorID
    WHERE U.UserID = @UserID
      AND U.Role = N'Instructor'
      AND U.IsActive = 1;

    IF @@ROWCOUNT = 0
        THROW 50011, 'Instructor profile was not found.', 1;
END;
GO

GRANT EXECUTE ON dbo.usp_InstructorUpdateOwnProfile TO [Instructor];
GO

------------------------------------------------------------------------
-- INSTRUCTOR ASSIGNED COURSES

CREATE OR ALTER VIEW dbo.vw_InstructorAssignedCourses
AS
SELECT
    C.CourseID,
    C.CourseName,
    C.Description,
    C.PublicInfo,
    C.ClassificationLevel,
    CA.AssignmentDate
FROM dbo.COURSE_ASSIGNMENTS CA
INNER JOIN dbo.INSTRUCTOR I
    ON I.InstructorID = CA.InstructorID
INNER JOIN dbo.USERS U
    ON U.InstructorID = I.InstructorID
INNER JOIN dbo.COURSE C
    ON C.CourseID = CA.CourseID
WHERE
    U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
    AND U.Role = N'Instructor'
    AND U.IsActive = 1;
GO

GRANT SELECT ON dbo.vw_InstructorAssignedCourses TO [Instructor];
GO

------------------------------------------------------------------------
-- INSTRUCTOR ASSIGNED GRADES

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
INNER JOIN dbo.INSTRUCTOR I
    ON I.InstructorID = CA.InstructorID
INNER JOIN dbo.USERS U
    ON U.InstructorID = I.InstructorID
WHERE
    U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
    AND U.Role = N'Instructor'
    AND U.IsActive = 1;
GO

GRANT SELECT ON dbo.vw_InstructorAssignedGrades TO [Instructor];
GO

------------------------------------------------------------------------
-- INSTRUCTOR UPDATE GRADES

CREATE OR ALTER PROCEDURE dbo.usp_InstructorUpdateGrade
    @GradeID INT,
    @EncryptedGrade VARBINARY(256)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'Instructor';

    UPDATE G
    SET G.GradeValueEncrypted = @EncryptedGrade
    FROM dbo.GRADES G
    INNER JOIN dbo.COURSE_ASSIGNMENTS CA
        ON CA.CourseID = G.CourseID
    INNER JOIN dbo.USERS U
        ON U.InstructorID = CA.InstructorID
    WHERE G.GradeID = @GradeID
      AND U.UserID = @UserID
      AND U.Role = N'Instructor'
      AND U.IsActive = 1;

    IF @@ROWCOUNT = 0
        THROW 50012, 'Grade not found or not assigned to this instructor.', 1;
END;
GO

GRANT EXECUTE ON dbo.usp_InstructorUpdateGrade TO [Instructor];
GO

------------------------------------------------------------------------
-- INSTRUCTOR UPDATE ATTENDANCE

CREATE OR ALTER PROCEDURE dbo.usp_InstructorUpdateAttendance
    @AttendanceID INT,
    @Status BIT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'Instructor';

    UPDATE A
    SET A.Status = @Status
    FROM dbo.ATTENDANCE A
    INNER JOIN dbo.COURSE_ASSIGNMENTS CA
        ON CA.CourseID = A.CourseID
    INNER JOIN dbo.USERS U
        ON U.InstructorID = CA.InstructorID
    WHERE A.AttendanceID = @AttendanceID
      AND U.UserID = @UserID
      AND U.Role = N'Instructor'
      AND U.IsActive = 1;

    IF @@ROWCOUNT = 0
        THROW 50013, 'Attendance record not found or not assigned to this instructor.', 1;
END;
GO

GRANT EXECUTE ON dbo.usp_InstructorUpdateAttendance TO [Instructor];
GO

------------------------------------------------------------------------
-- TA UPDATE ATTENDANCE

CREATE OR ALTER PROCEDURE dbo.usp_TAUpdateAttendance
    @AttendanceID INT,
    @Status BIT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'TA';

    UPDATE A
    SET A.Status = @Status
    FROM dbo.ATTENDANCE A
    INNER JOIN dbo.COURSE_ASSIGNMENTS CA
        ON CA.CourseID = A.CourseID
    INNER JOIN dbo.USERS U
        ON U.UserID = CA.TAUserID
    WHERE A.AttendanceID = @AttendanceID
      AND U.UserID = @UserID
      AND U.Role = N'TA'
      AND U.IsActive = 1;

    IF @@ROWCOUNT = 0
        THROW 50014, 'Attendance record not found or not assigned to this TA.', 1;
END;
GO

GRANT EXECUTE ON dbo.usp_TAUpdateAttendance TO [TA];
GO

------------------------------------------------------------------------
-- TA ASSIGNED COURSES

CREATE OR ALTER VIEW dbo.vw_TAAssignedCourses
AS
SELECT
    C.CourseID,
    C.CourseName,
    C.Description,
    C.PublicInfo,
    C.ClassificationLevel,
    CA.AssignmentDate
FROM dbo.COURSE_ASSIGNMENTS CA
INNER JOIN dbo.USERS U
    ON U.UserID = CA.TAUserID
INNER JOIN dbo.COURSE C
    ON C.CourseID = CA.CourseID
WHERE
    U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
    AND U.Role = N'TA'
    AND U.IsActive = 1;
GO

GRANT SELECT ON dbo.vw_TAAssignedCourses TO [TA];
GO

GRANT EXECUTE ON dbo.usp_TAUpdateAttendance TO [TA];
GO

------------------------------------------------------------------------
-- INSTRUCTOR ASSIGNED ATTENDANCE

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
WHERE
    U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
    AND U.Role = N'Instructor'
    AND U.IsActive = 1;
GO

GRANT SELECT
ON dbo.vw_InstructorAssignedAttendance
TO [Instructor];
GO

------------------------------------------------------------------------
-- STUDENT OWN PROFILE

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
WHERE
    U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
    AND U.Role = N'Student'
    AND U.IsActive = 1;
GO

------------------------------------------------------------------------
-- STUDENT ENROLLED COURSES

CREATE OR ALTER VIEW dbo.vw_StudentEnrolledCourses
AS
SELECT
    C.CourseID,
    C.CourseName,
    C.Description,
    C.PublicInfo,
    E.EnrollmentDate,
    E.Status
FROM dbo.ENROLLMENTS E
INNER JOIN dbo.USERS U
    ON U.StudentID = E.StudentID
INNER JOIN dbo.COURSE C
    ON C.CourseID = E.CourseID
WHERE
    U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
    AND U.Role = N'Student'
    AND U.IsActive = 1;
GO

GRANT SELECT ON dbo.vw_StudentOwnProfile TO [Student];
GO

GRANT SELECT ON dbo.vw_StudentEnrolledCourses TO [Student];
GO

GRANT SELECT ON dbo.vw_StudentOwnAttendance TO [Student];
GO

GRANT SELECT ON dbo.vw_PublicCourses TO [Student];
GO

------------------------------------------------------------------------
-- ADMIN UPDATE USER ROLE

CREATE OR ALTER PROCEDURE dbo.usp_AdminUpdateUserRole
    @TargetUserID INT,
    @NewRole NVARCHAR(20),
    @TAFullName NVARCHAR(100) = NULL,
    @TAEmail NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @CurrentUserID INT =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'Admin';

    IF @NewRole NOT IN
       (N'Admin', N'Instructor', N'TA', N'Student', N'Guest')
    BEGIN
        THROW 50010, 'Invalid role name.', 1;
    END;

    IF @TargetUserID = @CurrentUserID
    BEGIN
        THROW 50011, 'You cannot change your own role.', 1;
    END;

    IF NOT EXISTS
    (
        SELECT 1
        FROM dbo.USERS
        WHERE UserID = @TargetUserID
    )
    BEGIN
        THROW 50012, 'Target user does not exist.', 1;
    END;

    IF @NewRole = N'Student'
       AND NOT EXISTS
       (
           SELECT 1
           FROM dbo.USERS
           WHERE UserID = @TargetUserID
             AND StudentID IS NOT NULL
             AND InstructorID IS NULL
       )
    BEGIN
        THROW 50013, 'Student role requires a valid Student profile.', 1;
    END;

    IF @NewRole = N'Instructor'
       AND NOT EXISTS
       (
           SELECT 1
           FROM dbo.USERS
           WHERE UserID = @TargetUserID
             AND InstructorID IS NOT NULL
             AND StudentID IS NULL
       )
    BEGIN
        THROW 50014, 'Instructor role requires a valid Instructor profile.', 1;
    END;

    IF @NewRole = N'TA'
       AND (NULLIF(LTRIM(RTRIM(@TAFullName)), N'') IS NULL
            OR NULLIF(LTRIM(RTRIM(@TAEmail)), N'') IS NULL)
    BEGIN
        THROW 50015, 'TA role requires a TA profile name and email.', 1;
    END;

    BEGIN TRY
        BEGIN TRANSACTION;

        UPDATE dbo.USERS
        SET
            Role = @NewRole,
            StudentID = CASE WHEN @NewRole = N'Student' THEN StudentID ELSE NULL END,
            InstructorID = CASE WHEN @NewRole = N'Instructor' THEN InstructorID ELSE NULL END
        WHERE UserID = @TargetUserID;

        IF @NewRole = N'TA'
        BEGIN
            IF EXISTS
            (
                SELECT 1
                FROM dbo.TA_PROFILE
                WHERE UserID = @TargetUserID
            )
            BEGIN
                UPDATE dbo.TA_PROFILE
                SET
                    FullName = LTRIM(RTRIM(@TAFullName)),
                    Email = LTRIM(RTRIM(@TAEmail))
                WHERE UserID = @TargetUserID;
            END
            ELSE
            BEGIN
                INSERT INTO dbo.TA_PROFILE
                (
                    UserID,
                    FullName,
                    Email
                )
                VALUES
                (
                    @TargetUserID,
                    LTRIM(RTRIM(@TAFullName)),
                    LTRIM(RTRIM(@TAEmail))
                );
            END;
        END
        ELSE
        BEGIN
            DELETE FROM dbo.TA_PROFILE
            WHERE UserID = @TargetUserID;
        END;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;

        THROW;
    END CATCH;

    SELECT
        UserID,
        Role AS UpdatedRole
    FROM dbo.USERS
    WHERE UserID = @TargetUserID;
END;
GO

GRANT EXECUTE ON dbo.usp_AdminUpdateUserRole TO [Admin];
GO

------------------------------------------------------------------------
-- GET CURRENT USER PERMISSIONS

GRANT EXECUTE ON dbo.usp_GetCurrentUser TO [Admin];
GRANT EXECUTE ON dbo.usp_GetCurrentUser TO [Instructor];
GRANT EXECUTE ON dbo.usp_GetCurrentUser TO [TA];
GRANT EXECUTE ON dbo.usp_GetCurrentUser TO [Student];
GRANT EXECUTE ON dbo.usp_GetCurrentUser TO [GuestRole];
GO

------------------------------------------------------------------------
-- ADMIN CREATE USER

CREATE OR ALTER PROCEDURE dbo.usp_AdminCreateUser
    @UsernameEncrypted VARBINARY(256),
    @UsernameLookupHash VARBINARY(32),
    @PasswordHash VARBINARY(64),
    @PasswordSalt VARBINARY(32),
    @Role NVARCHAR(20),
    @ClearanceLevel INT,
    @StudentID INT = NULL,
    @InstructorID INT = NULL,
    @TAFullName NVARCHAR(100) = NULL,
    @TAEmail NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'Admin';

    IF @UsernameEncrypted IS NULL
       OR DATALENGTH(@UsernameEncrypted) = 0
       OR @UsernameLookupHash IS NULL
       OR DATALENGTH(@UsernameLookupHash) = 0
       OR @PasswordHash IS NULL
       OR DATALENGTH(@PasswordHash) = 0
       OR @PasswordSalt IS NULL
       OR DATALENGTH(@PasswordSalt) = 0
    BEGIN
        THROW 50020, 'Required account security values are missing.', 1;
    END;

    IF @Role NOT IN
       (N'Admin', N'Instructor', N'TA', N'Student', N'Guest')
    BEGIN
        THROW 50021, 'Invalid role.', 1;
    END;

    IF @ClearanceLevel NOT BETWEEN 1 AND 4
    BEGIN
        THROW 50022, 'Clearance level must be between 1 and 4.', 1;
    END;

    IF @Role = N'Student'
       AND (@StudentID IS NULL OR @InstructorID IS NOT NULL)
    BEGIN
        THROW 50023, 'Student account requires only a StudentID.', 1;
    END;

    IF @Role = N'Instructor'
       AND (@InstructorID IS NULL OR @StudentID IS NOT NULL)
    BEGIN
        THROW 50024, 'Instructor account requires only an InstructorID.', 1;
    END;

    IF @Role NOT IN (N'Student', N'Instructor')
       AND (@StudentID IS NOT NULL OR @InstructorID IS NOT NULL)
    BEGIN
        THROW 50025, 'This role cannot have a Student or Instructor profile.', 1;
    END;

    IF @Role = N'TA'
       AND (NULLIF(LTRIM(RTRIM(@TAFullName)), N'') IS NULL
            OR NULLIF(LTRIM(RTRIM(@TAEmail)), N'') IS NULL)
    BEGIN
        THROW 50027, 'TA account requires a TA profile name and email.', 1;
    END;

    IF @Role <> N'TA'
       AND (@TAFullName IS NOT NULL OR @TAEmail IS NOT NULL)
    BEGIN
        THROW 50028, 'TA profile details are only allowed for TA accounts.', 1;
    END;

    IF EXISTS
    (
        SELECT 1
        FROM dbo.USERS
        WHERE UsernameLookupHash = @UsernameLookupHash
    )
    BEGIN
        THROW 50026, 'Username already exists.', 1;
    END;

    DECLARE @NewUserID INT;

    BEGIN TRY
        BEGIN TRANSACTION;

        INSERT INTO dbo.USERS
        (
            UsernameEncrypted,
            UsernameLookupHash,
            PasswordHash,
            PasswordSalt,
            Role,
            ClearanceLevel,
            StudentID,
            InstructorID,
            IsActive
        )
        VALUES
        (
            @UsernameEncrypted,
            @UsernameLookupHash,
            @PasswordHash,
            @PasswordSalt,
            @Role,
            @ClearanceLevel,
            @StudentID,
            @InstructorID,
            1
        );

        SET @NewUserID = CONVERT(INT, SCOPE_IDENTITY());

        IF @Role = N'TA'
        BEGIN
            INSERT INTO dbo.TA_PROFILE
            (
                UserID,
                FullName,
                Email
            )
            VALUES
            (
                @NewUserID,
                LTRIM(RTRIM(@TAFullName)),
                LTRIM(RTRIM(@TAEmail))
            );
        END;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;

        THROW;
    END CATCH;

    SELECT @NewUserID AS NewUserID;
END;
GO

GRANT EXECUTE ON dbo.usp_AdminCreateUser TO [Admin];
GO

------------------------------------------------------------------------
-- RBAC DENY PERMISSIONS

DENY SELECT
ON OBJECT::dbo.vw_InstructorAssignedGrades
TO [TA], [Student], [GuestRole];

DENY EXECUTE
ON OBJECT::dbo.usp_InstructorUpdateGrade
TO [TA], [Student], [GuestRole];

DENY SELECT
ON OBJECT::dbo.vw_AdminUsers
TO [Instructor], [TA], [Student], [GuestRole];

DENY EXECUTE
ON OBJECT::dbo.usp_AdminCreateUser
TO [Instructor], [TA], [Student], [GuestRole];

DENY EXECUTE
ON OBJECT::dbo.usp_AdminUpdateUserRole
TO [Instructor], [TA], [Student], [GuestRole];

DENY EXECUTE
ON OBJECT::dbo.usp_AdminToggleUser
TO [Instructor], [TA], [Student], [GuestRole];

DENY EXECUTE
ON OBJECT::dbo.usp_InstructorUpdateAttendance
TO [Student], [GuestRole];

DENY EXECUTE
ON OBJECT::dbo.usp_TAUpdateAttendance
TO [Student], [GuestRole];

DENY EXECUTE
ON OBJECT::dbo.usp_InstructorUpdateOwnProfile
TO [Student], [GuestRole];

DENY SELECT
ON OBJECT::dbo.vw_InstructorOwnProfile
TO [GuestRole];

DENY SELECT
ON OBJECT::dbo.vw_InstructorAssignedAttendance
TO [GuestRole];
GO

------------------------------------------------------------------------
-- ADMIN VIEW ALL GRADES

CREATE OR ALTER VIEW dbo.vw_AdminGrades
AS
SELECT
    GradeID,
    StudentID,
    CourseID,
    GradeValueEncrypted,
    DateEntered,
    IsPublished,
    ClassificationLevel
FROM dbo.GRADES;
GO

GRANT SELECT
ON OBJECT::dbo.vw_AdminGrades
TO [Admin];
GO

------------------------------------------------------------------------
-- ADMIN UPDATE GRADES

CREATE OR ALTER PROCEDURE dbo.usp_AdminUpdateGrade
    @GradeID INT,
    @EncryptedGrade VARBINARY(256),
    @IsPublished BIT = NULL
AS
BEGIN
    SET NOCOUNT ON;

    EXEC dbo.usp_RequireRole
        @RequiredRole = N'Admin';

    IF @EncryptedGrade IS NULL
    BEGIN
        THROW 50010, 'Encrypted grade cannot be NULL.', 1;
    END;

    UPDATE dbo.GRADES
    SET
        GradeValueEncrypted = @EncryptedGrade,
        IsPublished = COALESCE(@IsPublished, IsPublished)
    WHERE GradeID = @GradeID;

    IF @@ROWCOUNT = 0
    BEGIN
        THROW 50011, 'Grade record was not found.', 1;
    END;
END;
GO

GRANT EXECUTE
ON OBJECT::dbo.usp_AdminUpdateGrade
TO [Admin];
GO

------------------------------------------------------------------------
-- DENY ACCESS TO NON-ADMIN ROLES

DENY SELECT
ON OBJECT::dbo.vw_AdminGrades
TO [Instructor], [TA], [Student], [GuestRole];
GO

DENY EXECUTE
ON OBJECT::dbo.usp_AdminUpdateGrade
TO [Instructor], [TA], [Student], [GuestRole];
GO

------------------------------------------------------------------------
-- VERIFY ADMIN PERMISSIONS

SELECT
    USER_NAME(dp.grantee_principal_id) AS DatabaseRole,
    OBJECT_NAME(dp.major_id) AS ObjectName,
    dp.permission_name,
    dp.state_desc
FROM sys.database_permissions dp
WHERE dp.major_id IN
(
    OBJECT_ID('dbo.vw_AdminGrades'),
    OBJECT_ID('dbo.usp_AdminUpdateGrade')
)
ORDER BY ObjectName, DatabaseRole;
GO
----------------------------------------
SELECT *
FROM dbo.COURSE;

SELECT
    ClassificationLevel,
    COUNT(*) AS CourseCount
FROM dbo.COURSE
GROUP BY ClassificationLevel;