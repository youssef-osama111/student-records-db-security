
USE DBS_Project;
GO

DECLARE @StudentID INT;
DECLARE @InstructorID INT;
DECLARE @CourseID INT;
DECLARE @EnrollmentID INT;

INSERT INTO dbo.STUDENT
(
    StudentNumberEncrypted,
    StudentNumberHash,
    FullName,
    Email,
    PhoneEncrypted,
    DOB,
    Department,
    ClearanceLevel,
    ClassificationLevel
)
VALUES
(
    CONVERT(VARBINARY(256), N'TEST-STUDENT-001'),
    HASHBYTES('SHA2_256', N'TEST-STUDENT-001'),
    N'Test Student',
    N'test.student001@example.com',
    NULL,
    '2005-01-15',
    N'Computer Science',
    2,
    2
);

SET @StudentID = SCOPE_IDENTITY();

INSERT INTO dbo.INSTRUCTOR
(
    FullName,
    Email,
    ClearanceLevel,
    ClassificationLevel
)
VALUES
(
    N'Test Instructor',
    N'test.instructor001@example.com',
    3,
    2
);

SET @InstructorID = SCOPE_IDENTITY();

INSERT INTO dbo.COURSE
(
    CourseName,
    Description,
    PublicInfo,
    ClassificationLevel
)
VALUES
(
    N'TEST Security Course',
    N'Test course for security validation',
    N'Public test course information',
    1
);

SET @CourseID = SCOPE_IDENTITY();

INSERT INTO dbo.ENROLLMENTS
(
    StudentID,
    CourseID,
    EnrollmentDate,
    Status,
    ClassificationLevel
)
VALUES
(
    @StudentID,
    @CourseID,
    CAST(GETDATE() AS DATE),
    N'Enrolled',
    2
);

SET @EnrollmentID = SCOPE_IDENTITY();

INSERT INTO dbo.GRADES
(
    StudentID,
    CourseID,
    GradeValueEncrypted,
    DateEntered,
    IsPublished,
    ClassificationLevel
)
VALUES
(
    @StudentID,
    @CourseID,
    0x01020304,
    SYSDATETIME(),
    0,
    3
);

INSERT INTO dbo.ATTENDANCE
(
    StudentID,
    CourseID,
    Status,
    DateRecorded,
    ClassificationLevel
)
VALUES
(
    @StudentID,
    @CourseID,
    1,
    SYSDATETIME(),
    3
);

SELECT
    @StudentID AS TestStudentID,
    @InstructorID AS TestInstructorID,
    @CourseID AS TestCourseID,
    @EnrollmentID AS TestEnrollmentID;

SELECT * FROM dbo.STUDENT
WHERE StudentID = @StudentID;

SELECT * FROM dbo.INSTRUCTOR
WHERE InstructorID = @InstructorID;

SELECT * FROM dbo.COURSE
WHERE CourseID = @CourseID;

SELECT * FROM dbo.ENROLLMENTS
WHERE EnrollmentID = @EnrollmentID;

SELECT * FROM dbo.GRADES
WHERE StudentID = @StudentID AND CourseID = @CourseID;

SELECT * FROM dbo.ATTENDANCE
WHERE StudentID = @StudentID AND CourseID = @CourseID;
GO
