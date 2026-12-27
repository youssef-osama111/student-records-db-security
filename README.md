# Student Records Management System — Database Security

A SQL Server database for a university student records system (SRMS), built as a team project for a database security course.

This repository is my part of the project: the schema, the role-based access layer, the multilevel security and flow control layer, the access matrix report, the inference control and encryption work, and the C# client helper. It implements the security controls in the database itself: role-based access control, multilevel security labels, flow control for transfers and exports, inference control on aggregate queries, and encryption of sensitive columns.

All of it is T-SQL. A small C# WinForms helper class shows how the client layer enforces the same decisions on screen.

## What it implements

**Role-based access control.** Five database roles: `Admin`, `Instructor`, `TA`, `Student`, `GuestRole`. Permissions are granted on views and stored procedures instead of base tables, so each role only reaches the rows it owns. A student sees their own profile, courses and attendance; a TA only the courses they are assigned to; an instructor only their own courses and grades; an admin everything. Role changes go through `usp_AdminUpdateUserRole`, and `RoleRequests` keeps the request history.

**Multilevel security.** Every user carries a clearance level and every record a classification level, both 1-4: Unclassified, Confidential, Secret, Top Secret. The rules follow Bell-LaPadula:

| Rule | Function | Meaning |
| --- | --- | --- |
| No read up | `fn_CanRead` | clearance >= classification |
| No write down | `fn_CanWrite` | clearance <= classification |
| No flow down | `fn_FlowAllowed` | data moves only to a level at or above its own |

Triggers on `GRADES`, `ATTENDANCE`, `STUDENT`, `INSTRUCTOR`, `COURSE` and `ENROLLMENTS` block declassification, so a record cannot be relabelled downwards by an update.

**Flow control.** `usp_Flow_CheckTransfer` and `usp_Flow_CheckExport` are authorization checks the application must call before a transfer, export, print, save or copy. They resolve the source and target classification, decide, and record the decision in `SECURITY_AUDIT_LOG` whether it is allowed or denied. The acting identity comes from `SESSION_CONTEXT('UserID')`, which the backend sets after it authenticates a user.

**Access matrix report.** `04_access_matrix_report.sql` evaluates every subject (role plus user) against every object (table and record) and prints the resulting read / write / transfer matrix. The access model can be reviewed in one result set instead of inferred from grants.

**Inference control.** `usp_Inference_DepartmentSummary` refuses an aggregate query over fewer than 3 students (minimum query set size), and `Inference_Query_Audit` records each answered query per user and department, so a chain of small queries cannot be walked down to one individual record.

**Encryption.** A database master key, a certificate and an AES-256 symmetric key. Student numbers and phone numbers are stored as ciphertext with a hash column for equality lookup, so plaintext never sits in a table column. Restricted views (`vw_Student_Restricted`, `vw_TA_Restricted`) expose only the columns each role needs.

## Repository layout

```
01_schema.sql                         tables, constraints, indexes
02_rbac.sql                           roles, grants, role-scoped views and procedures
03_flow_control_mls.sql               clearance functions, MLS views, flow checks, audit log, declassification triggers
04_access_matrix_report.sql           full subject x object access matrix
05_inference_control_encryption.sql   master key, certificate, AES-256 key, inference control, restricted views
99_test_data.sql                      sample student, instructor, course and enrollment
FlowControlGui.cs                     WinForms client helper for the same checks
README.md                             this file


```

## How to run

1. SQL Server 2019 or later, with SQL Server Management Studio (or Azure Data Studio).
2. Open and run the scripts in order: `01`, `02`, `03`, `04`, `05`, then `99`. The first script creates the `DBS_Project` database.
3. Before running `05`, replace the placeholder master key password with your own. It is deliberately a `CHANGE_ME` value, and a real key password should never be committed.
4. To test the security layer as a user, set the session identity first:

```sql
EXEC sys.sp_set_session_context @key = N'UserID', @value = 1;
```

then call the procedures or select from the views for that user's role.

## Design notes and limits

- The database does not authenticate anyone. It trusts `SESSION_CONTEXT('UserID')`, so the application must set it only after a successful login. The flow checks return a decision; the client is responsible for acting on it.
- The scripts are written to be re-runnable (`IF NOT EXISTS`, `CREATE OR ALTER`).
- `FlowControlGui.cs` is a helper class, not a complete application: it sets the session user, calls the check procedures, and blocks copy / cut / paste / print shortcuts on protected WinForms controls. No project file is included.
- All data in `99_test_data.sql` is synthetic. No real student records are in this repository.
