USE [master];
GO

IF DB_ID(N'DBS_Project') IS NULL
BEGIN
    CREATE DATABASE [DBS_Project];
END;
GO

USE [DBS_Project];
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

IF OBJECT_ID(N'dbo.STUDENT', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.STUDENT
    (
        StudentID INT IDENTITY(1,1) NOT NULL,
        StudentNumberEncrypted VARBINARY(256) NOT NULL,
        StudentNumberHash VARBINARY(32) NOT NULL,
        FullName NVARCHAR(100) NOT NULL,
        Email NVARCHAR(100) NOT NULL,
        PhoneEncrypted VARBINARY(256) NULL,
        DOB DATE NULL,
        Department NVARCHAR(50) NULL,
        ClearanceLevel INT NOT NULL
            CONSTRAINT DF_STUDENT_Clearance DEFAULT (2),
        ClassificationLevel INT NOT NULL
            CONSTRAINT DF_STUDENT_Classification DEFAULT (2),

        CONSTRAINT PK_STUDENT PRIMARY KEY (StudentID),
        CONSTRAINT UQ_STUDENT_NumberHash UNIQUE (StudentNumberHash),
        CONSTRAINT UQ_STUDENT_Email UNIQUE (Email),
        CONSTRAINT CK_STUDENT_Clearance
            CHECK (ClearanceLevel BETWEEN 1 AND 4),
        CONSTRAINT CK_STUDENT_Classification
            CHECK (ClassificationLevel BETWEEN 1 AND 4)
    );
END;
GO

IF OBJECT_ID(N'dbo.INSTRUCTOR', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.INSTRUCTOR
    (
        InstructorID INT IDENTITY(1,1) NOT NULL,
        FullName NVARCHAR(100) NOT NULL,
        Email NVARCHAR(100) NOT NULL,
        ClearanceLevel INT NOT NULL
            CONSTRAINT DF_INSTRUCTOR_Clearance DEFAULT (3),
        ClassificationLevel INT NOT NULL
            CONSTRAINT DF_INSTRUCTOR_Classification DEFAULT (2),

        CONSTRAINT PK_INSTRUCTOR PRIMARY KEY (InstructorID),
        CONSTRAINT UQ_INSTRUCTOR_Email UNIQUE (Email),
        CONSTRAINT CK_INSTRUCTOR_Clearance
            CHECK (ClearanceLevel BETWEEN 1 AND 4),
        CONSTRAINT CK_INSTRUCTOR_Classification
            CHECK (ClassificationLevel BETWEEN 1 AND 4)
    );
END;
GO

IF OBJECT_ID(N'dbo.COURSE', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.COURSE
    (
        CourseID INT IDENTITY(1,1) NOT NULL,
        CourseName NVARCHAR(100) NOT NULL,
        [Description] NVARCHAR(MAX) NULL,
        PublicInfo NVARCHAR(MAX) NULL,
        ClassificationLevel INT NOT NULL
            CONSTRAINT DF_COURSE_Classification DEFAULT (1),

        CONSTRAINT PK_COURSE PRIMARY KEY (CourseID),
        CONSTRAINT CK_COURSE_Classification
            CHECK (ClassificationLevel BETWEEN 1 AND 4)
    );
END;
GO

IF OBJECT_ID(N'dbo.USERS', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.USERS
    (
        UserID INT IDENTITY(1,1) NOT NULL,
        UsernameEncrypted VARBINARY(256) NOT NULL,
        UsernameLookupHash VARBINARY(32) NOT NULL,
        PasswordHash VARBINARY(64) NOT NULL,
        PasswordSalt VARBINARY(32) NOT NULL,
        [Role] NVARCHAR(20) NOT NULL,
        ClearanceLevel INT NOT NULL
            CONSTRAINT DF_USERS_Clearance DEFAULT (1),
        StudentID INT NULL,
        InstructorID INT NULL,
        IsActive BIT NOT NULL
            CONSTRAINT DF_USERS_IsActive DEFAULT (1),

        CONSTRAINT PK_USERS PRIMARY KEY (UserID),
        CONSTRAINT UQ_USERS_UsernameHash UNIQUE (UsernameLookupHash),

        CONSTRAINT FK_USERS_STUDENT
            FOREIGN KEY (StudentID)
            REFERENCES dbo.STUDENT(StudentID),

        CONSTRAINT FK_USERS_INSTRUCTOR
            FOREIGN KEY (InstructorID)
            REFERENCES dbo.INSTRUCTOR(InstructorID),

        CONSTRAINT CK_USERS_Role
            CHECK ([Role] IN
            (
                N'Admin',
                N'Instructor',
                N'TA',
                N'Student',
                N'Guest'
            )),

        CONSTRAINT CK_USERS_Clearance
            CHECK (ClearanceLevel BETWEEN 1 AND 4),

        CONSTRAINT CK_USERS_ProfileLink
            CHECK (StudentID IS NULL OR InstructorID IS NULL)
    );
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE name = N'UX_USERS_STUDENT'
      AND object_id = OBJECT_ID(N'dbo.USERS')
)
BEGIN
    CREATE UNIQUE INDEX UX_USERS_STUDENT
        ON dbo.USERS(StudentID)
        WHERE StudentID IS NOT NULL;
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE name = N'UX_USERS_INSTRUCTOR'
      AND object_id = OBJECT_ID(N'dbo.USERS')
)
BEGIN
    CREATE UNIQUE INDEX UX_USERS_INSTRUCTOR
        ON dbo.USERS(InstructorID)
        WHERE InstructorID IS NOT NULL;
END;
GO

IF OBJECT_ID(N'dbo.TA_PROFILE', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.TA_PROFILE
    (
        UserID INT NOT NULL,
        FullName NVARCHAR(100) NOT NULL,
        Email NVARCHAR(100) NOT NULL,

        CONSTRAINT PK_TA_PROFILE
            PRIMARY KEY (UserID),

        CONSTRAINT FK_TA_PROFILE_USERS
            FOREIGN KEY (UserID)
            REFERENCES dbo.USERS(UserID)
    );
END;
GO

CREATE OR ALTER VIEW dbo.vw_TAOwnProfile
AS
SELECT
    U.UserID,
    U.Role,
    U.ClearanceLevel,
    U.IsActive,
    TP.FullName,
    TP.Email
FROM dbo.USERS AS U
INNER JOIN dbo.TA_PROFILE AS TP
    ON U.UserID = TP.UserID
WHERE
    U.UserID = TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'))
    AND U.Role = N'TA'
    AND U.IsActive = 1;
GO

CREATE OR ALTER PROCEDURE dbo.usp_TAUpdateOwnProfile
    @FullName NVARCHAR(100),
    @Email NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT =
        TRY_CONVERT(INT, SESSION_CONTEXT(N'UserID'));

    IF @UserID IS NULL
        THROW 50001, 'User session is missing.', 1;

    IF NOT EXISTS
    (
        SELECT 1
        FROM dbo.USERS
        WHERE UserID = @UserID
          AND Role = N'TA'
          AND IsActive = 1
    )
        THROW 50002, 'Active TA account required.', 1;

    IF NULLIF(LTRIM(RTRIM(@FullName)), N'') IS NULL
        THROW 50003, 'Full name is required.', 1;

    IF NULLIF(LTRIM(RTRIM(@Email)), N'') IS NULL
        THROW 50004, 'Email is required.', 1;

    UPDATE dbo.TA_PROFILE
    SET
        FullName = LTRIM(RTRIM(@FullName)),
        Email = LTRIM(RTRIM(@Email))
    WHERE UserID = @UserID;

    IF @@ROWCOUNT = 0
        THROW 50005, 'TA profile was not found.', 1;
END;
GO

GRANT SELECT ON OBJECT::dbo.vw_TAOwnProfile
TO TA;

GRANT EXECUTE ON OBJECT::dbo.usp_TAUpdateOwnProfile
TO TA;

DENY SELECT ON OBJECT::dbo.vw_TAOwnProfile
TO Admin, Instructor, Student, GuestRole;

DENY EXECUTE ON OBJECT::dbo.usp_TAUpdateOwnProfile
TO Admin, Instructor, Student, GuestRole;
GO

IF OBJECT_ID(N'dbo.ENROLLMENTS', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.ENROLLMENTS
    (
        EnrollmentID INT IDENTITY(1,1) NOT NULL,
        StudentID INT NOT NULL,
        CourseID INT NOT NULL,
        EnrollmentDate DATE NOT NULL
            CONSTRAINT DF_ENROLLMENTS_Date
            DEFAULT (CONVERT(DATE, GETDATE())),
        [Status] NVARCHAR(20) NOT NULL
            CONSTRAINT DF_ENROLLMENTS_Status
            DEFAULT (N'Enrolled'),
        ClassificationLevel INT NOT NULL
            CONSTRAINT DF_ENROLLMENTS_Classification
            DEFAULT (2),

        CONSTRAINT PK_ENROLLMENTS PRIMARY KEY (EnrollmentID),

        CONSTRAINT UQ_ENROLLMENTS_Student_Course
            UNIQUE (StudentID, CourseID),

        CONSTRAINT FK_ENROLLMENTS_STUDENT
            FOREIGN KEY (StudentID)
            REFERENCES dbo.STUDENT(StudentID),

        CONSTRAINT FK_ENROLLMENTS_COURSE
            FOREIGN KEY (CourseID)
            REFERENCES dbo.COURSE(CourseID),

        CONSTRAINT CK_ENROLLMENTS_Status
            CHECK ([Status] IN
            (
                N'Enrolled',
                N'Completed',
                N'Dropped'
            )),

        CONSTRAINT CK_ENROLLMENTS_Classification
            CHECK (ClassificationLevel BETWEEN 1 AND 4)
    );
END;
GO

IF OBJECT_ID(N'dbo.GRADES', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.GRADES
    (
        GradeID INT IDENTITY(1,1) NOT NULL,
        StudentID INT NOT NULL,
        CourseID INT NOT NULL,
        GradeValueEncrypted VARBINARY(256) NOT NULL,
        DateEntered DATETIME2(0) NOT NULL
            CONSTRAINT DF_GRADES_DateEntered
            DEFAULT (SYSDATETIME()),
        IsPublished BIT NOT NULL
            CONSTRAINT DF_GRADES_IsPublished
            DEFAULT (0),
        ClassificationLevel INT NOT NULL
            CONSTRAINT DF_GRADES_Classification
            DEFAULT (3),

        CONSTRAINT PK_GRADES PRIMARY KEY (GradeID),

        CONSTRAINT UQ_GRADES_Student_Course
            UNIQUE (StudentID, CourseID),

        CONSTRAINT FK_GRADES_ENROLLMENTS
            FOREIGN KEY (StudentID, CourseID)
            REFERENCES dbo.ENROLLMENTS(StudentID, CourseID),

        CONSTRAINT CK_GRADES_Classification
            CHECK (ClassificationLevel BETWEEN 1 AND 4)
    );
END;
GO

IF OBJECT_ID(N'dbo.ATTENDANCE', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.ATTENDANCE
    (
        AttendanceID INT IDENTITY(1,1) NOT NULL,
        StudentID INT NOT NULL,
        CourseID INT NOT NULL,
        [Status] BIT NOT NULL,
        DateRecorded DATETIME2(0) NOT NULL
            CONSTRAINT DF_ATTENDANCE_DateRecorded
            DEFAULT (SYSDATETIME()),
        ClassificationLevel INT NOT NULL
            CONSTRAINT DF_ATTENDANCE_Classification
            DEFAULT (3),

        CONSTRAINT PK_ATTENDANCE PRIMARY KEY (AttendanceID),

        CONSTRAINT UQ_ATTENDANCE_Student_Course_Date
            UNIQUE (StudentID, CourseID, DateRecorded),

        CONSTRAINT FK_ATTENDANCE_ENROLLMENTS
            FOREIGN KEY (StudentID, CourseID)
            REFERENCES dbo.ENROLLMENTS(StudentID, CourseID),

        CONSTRAINT CK_ATTENDANCE_Classification
            CHECK (ClassificationLevel BETWEEN 1 AND 4)
    );
END;
GO

IF OBJECT_ID(N'dbo.COURSE_ASSIGNMENTS', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.COURSE_ASSIGNMENTS
    (
        AssignmentID INT IDENTITY(1,1) NOT NULL,
        CourseID INT NOT NULL,
        InstructorID INT NULL,
        TAUserID INT NULL,
        AssignmentDate DATE NOT NULL
            CONSTRAINT DF_ASSIGNMENTS_Date
            DEFAULT (CONVERT(DATE, GETDATE())),

        CONSTRAINT PK_COURSE_ASSIGNMENTS
            PRIMARY KEY (AssignmentID),

        CONSTRAINT FK_ASSIGNMENTS_COURSE
            FOREIGN KEY (CourseID)
            REFERENCES dbo.COURSE(CourseID),

        CONSTRAINT FK_ASSIGNMENTS_INSTRUCTOR
            FOREIGN KEY (InstructorID)
            REFERENCES dbo.INSTRUCTOR(InstructorID),

        CONSTRAINT FK_ASSIGNMENTS_TA
            FOREIGN KEY (TAUserID)
            REFERENCES dbo.USERS(UserID),

        CONSTRAINT CK_ASSIGNMENTS_OneStaff
            CHECK
            (
                (InstructorID IS NOT NULL AND TAUserID IS NULL)
                OR
                (InstructorID IS NULL AND TAUserID IS NOT NULL)
            )
    );
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE name = N'UX_ASSIGNMENT_INSTRUCTOR'
      AND object_id = OBJECT_ID(N'dbo.COURSE_ASSIGNMENTS')
)
BEGIN
    CREATE UNIQUE INDEX UX_ASSIGNMENT_INSTRUCTOR
        ON dbo.COURSE_ASSIGNMENTS(CourseID, InstructorID)
        WHERE InstructorID IS NOT NULL;
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE name = N'UX_ASSIGNMENT_TA'
      AND object_id = OBJECT_ID(N'dbo.COURSE_ASSIGNMENTS')
)
BEGIN
    CREATE UNIQUE INDEX UX_ASSIGNMENT_TA
        ON dbo.COURSE_ASSIGNMENTS(CourseID, TAUserID)
        WHERE TAUserID IS NOT NULL;
END;
GO

IF OBJECT_ID(N'dbo.RoleRequests', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.RoleRequests
    (
        RequestID INT IDENTITY(1,1) NOT NULL,
        UserID INT NOT NULL,
        CurrentRole NVARCHAR(20) NOT NULL,
        RequestedRole NVARCHAR(20) NOT NULL,
        Reason NVARCHAR(500) NOT NULL,
        Comments NVARCHAR(500) NULL,
        RequestDate DATETIME2(0) NOT NULL
            CONSTRAINT DF_RoleRequests_Date
            DEFAULT (SYSDATETIME()),
        [Status] NVARCHAR(20) NOT NULL
            CONSTRAINT DF_RoleRequests_Status
            DEFAULT (N'Pending'),
        ReviewedBy INT NULL,
        ReviewedAt DATETIME2(0) NULL,

        CONSTRAINT PK_RoleRequests
            PRIMARY KEY (RequestID),

        CONSTRAINT FK_RoleRequests_User
            FOREIGN KEY (UserID)
            REFERENCES dbo.USERS(UserID),

        CONSTRAINT FK_RoleRequests_Reviewer
            FOREIGN KEY (ReviewedBy)
            REFERENCES dbo.USERS(UserID),

        CONSTRAINT CK_RoleRequests_CurrentRole
            CHECK (CurrentRole IN
            (
                N'Admin',
                N'Instructor',
                N'TA',
                N'Student',
                N'Guest'
            )),

        CONSTRAINT CK_RoleRequests_RequestedRole
            CHECK (RequestedRole IN
            (
                N'TA',
                N'Instructor'
            )),

        CONSTRAINT CK_RoleRequests_Status
            CHECK ([Status] IN
            (
                N'Pending',
                N'Approved',
                N'Denied'
            )),

        CONSTRAINT CK_RoleRequests_DifferentRole
            CHECK (CurrentRole <> RequestedRole)
    );
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE name = N'IX_RoleRequests_Status_Date'
      AND object_id = OBJECT_ID(N'dbo.RoleRequests')
)
BEGIN
    CREATE INDEX IX_RoleRequests_Status_Date
        ON dbo.RoleRequests([Status], RequestDate DESC);
END;
GO

/*check
USE DBS_Project;
GO

SELECT * FROM dbo.STUDENT;
SELECT * FROM dbo.INSTRUCTOR;
SELECT * FROM dbo.COURSE;
SELECT * FROM dbo.GRADES;
SELECT * FROM dbo.ATTENDANCE;
SELECT * FROM dbo.USERS;
SELECT * FROM dbo.ENROLLMENTS;
SELECT * FROM dbo.COURSE_ASSIGNMENTS;
SELECT * FROM dbo.RoleRequests;

-- Check database
SELECT DB_NAME() AS CurrentDatabase;
GO

-- Check existing tables
SELECT name AS TableName
FROM sys.tables
ORDER BY name;
GO

-- Check existing database roles
SELECT name AS RoleName
FROM sys.database_principals
WHERE type = 'R'
ORDER BY name;
GO

-- Check application users
SELECT UserID, Role, ClearanceLevel, IsActive
FROM dbo.USERS;
GO


USE DBS_Project;
GO

SELECT
    name AS ConstraintName,
    definition
FROM sys.check_constraints
WHERE parent_object_id = OBJECT_ID('dbo.USERS');
GO