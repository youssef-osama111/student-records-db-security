using System;
using System.Data;
using System.Data.SqlClient;
using System.Windows.Forms;

namespace SRMS
{
    public static class FlowGui
    {
        public static void SetSessionUser(SqlConnection conn, int userId)
        {
            if (conn == null) throw new ArgumentNullException(nameof(conn));
            if (conn.State != ConnectionState.Open) throw new InvalidOperationException("The SQL connection must be open.");
            if (userId <= 0) throw new ArgumentOutOfRangeException(nameof(userId));

            using (var cmd = new SqlCommand("sys.sp_set_session_context", conn))
            {
                cmd.CommandType = CommandType.StoredProcedure;
                cmd.Parameters.Add("@key", SqlDbType.NVarChar, 128).Value = "UserID";
                cmd.Parameters.Add("@value", SqlDbType.Variant).Value = userId;
                cmd.ExecuteNonQuery();
            }
        }

        public static bool IsExportAllowed(SqlConnection conn, string objectType, int recordId, string action, out string reason)
        {
            return ExecutePermissionCheck(
                conn,
                "dbo.usp_Flow_CheckExport",
                new[]
                {
                    new SqlParameter("@ObjectType", SqlDbType.NVarChar, 50) { Value = objectType },
                    new SqlParameter("@RecordID", SqlDbType.Int) { Value = recordId },
                    new SqlParameter("@Action", SqlDbType.NVarChar, 20) { Value = action }
                },
                out reason);
        }

        public static bool IsTransferAllowed(
            SqlConnection conn,
            string sourceType,
            int sourceId,
            string targetType,
            int targetId,
            string action,
            out string reason)
        {
            return ExecutePermissionCheck(
                conn,
                "dbo.usp_Flow_CheckTransfer",
                new[]
                {
                    new SqlParameter("@SourceType", SqlDbType.NVarChar, 50) { Value = sourceType },
                    new SqlParameter("@SourceID", SqlDbType.Int) { Value = sourceId },
                    new SqlParameter("@TargetType", SqlDbType.NVarChar, 50) { Value = targetType },
                    new SqlParameter("@TargetID", SqlDbType.Int) { Value = targetId },
                    new SqlParameter("@Action", SqlDbType.NVarChar, 20) { Value = action }
                },
                out reason);
        }

        public static bool CheckRead(SqlConnection conn, int objectClassification, string action, out string reason)
        {
            return ExecutePermissionCheck(
                conn,
                "dbo.usp_MLS_CheckRead",
                new[]
                {
                    new SqlParameter("@ObjectClassification", SqlDbType.Int) { Value = objectClassification },
                    new SqlParameter("@Action", SqlDbType.NVarChar, 20) { Value = action }
                },
                out reason);
        }

        public static bool CheckWrite(SqlConnection conn, int targetClassification, string action, out string reason)
        {
            return ExecutePermissionCheck(
                conn,
                "dbo.usp_MLS_CheckWrite",
                new[]
                {
                    new SqlParameter("@TargetClassification", SqlDbType.Int) { Value = targetClassification },
                    new SqlParameter("@Action", SqlDbType.NVarChar, 20) { Value = action }
                },
                out reason);
        }

        private static bool ExecutePermissionCheck(
            SqlConnection conn,
            string procedureName,
            SqlParameter[] parameters,
            out string reason)
        {
            if (conn == null) throw new ArgumentNullException(nameof(conn));
            if (conn.State != ConnectionState.Open) throw new InvalidOperationException("The SQL connection must be open.");

            using (var cmd = new SqlCommand(procedureName, conn))
            {
                cmd.CommandType = CommandType.StoredProcedure;
                cmd.Parameters.AddRange(parameters);

                using (var reader = cmd.ExecuteReader())
                {
                    if (!reader.Read())
                    {
                        reason = "The security procedure did not return a decision.";
                        return false;
                    }

                    int allowedOrdinal = reader.GetOrdinal("Allowed");
                    int reasonOrdinal = reader.GetOrdinal("Reason");

                    bool allowed = !reader.IsDBNull(allowedOrdinal) && Convert.ToBoolean(reader.GetValue(allowedOrdinal));
                    reason = reader.IsDBNull(reasonOrdinal) ? string.Empty : Convert.ToString(reader.GetValue(reasonOrdinal));
                    return allowed;
                }
            }
        }

        public static bool ApplyExportRules(
            SqlConnection conn,
            string objectType,
            int recordId,
            params Control[] buttons)
        {
            string reason;
            bool allowed = IsExportAllowed(conn, objectType, recordId, "EXPORT", out reason);

            if (buttons != null)
            {
                foreach (Control control in buttons)
                {
                    if (control != null) control.Enabled = allowed;
                }
            }

            return allowed;
        }

        public static bool ApplyPrintRules(
            SqlConnection conn,
            string objectType,
            int recordId,
            Control printButton)
        {
            string reason;
            bool allowed = IsExportAllowed(conn, objectType, recordId, "PRINT", out reason);
            if (printButton != null) printButton.Enabled = allowed;
            return allowed;
        }

        public static bool ApplySaveRules(
            SqlConnection conn,
            string objectType,
            int recordId,
            Control saveButton)
        {
            string reason;
            bool allowed = IsExportAllowed(conn, objectType, recordId, "SAVE", out reason);
            if (saveButton != null) saveButton.Enabled = allowed;
            return allowed;
        }

        public static void Protect(Control root, int classification)
        {
            if (root == null) return;
            ApplyProtection(root, classification >= 3);
        }

        private static void ApplyProtection(Control control, bool protect)
        {
            if (control is DataGridView grid)
            {
                grid.ClipboardCopyMode = protect
                    ? DataGridViewClipboardCopyMode.Disable
                    : DataGridViewClipboardCopyMode.EnableWithAutoHeaderText;

                grid.EditingControlShowing -= Grid_EditingControlShowing;
                if (protect) grid.EditingControlShowing += Grid_EditingControlShowing;

                grid.ContextMenuStrip = protect ? new ContextMenuStrip() : null;
            }
            else if (control is TextBoxBase textBox)
            {
                textBox.ShortcutsEnabled = !protect;
                textBox.ContextMenuStrip = protect ? new ContextMenuStrip() : null;
            }

            foreach (Control child in control.Controls)
            {
                ApplyProtection(child, protect);
            }
        }

        private static void Grid_EditingControlShowing(object sender, DataGridViewEditingControlShowingEventArgs e)
        {
            if (e.Control is TextBoxBase textBox)
            {
                textBox.ShortcutsEnabled = false;
                textBox.ContextMenuStrip = new ContextMenuStrip();
            }
        }

        public static bool IsBlockedKey(Keys keyData)
        {
            return keyData == (Keys.Control | Keys.C)
                || keyData == (Keys.Control | Keys.X)
                || keyData == (Keys.Control | Keys.V)
                || keyData == (Keys.Control | Keys.Insert)
                || keyData == (Keys.Shift | Keys.Insert)
                || keyData == (Keys.Shift | Keys.Delete)
                || keyData == (Keys.Control | Keys.P)
                || keyData == (Keys.Control | Keys.S);
        }

        public static bool HandleBlockedKey(Keys keyData)
        {
            return IsBlockedKey(keyData);
        }

        public static int LevelOf(DataTable table, int screenDefault)
        {
            int max = screenDefault;

            if (table != null && table.Columns.Contains("ClassificationLevel"))
            {
                foreach (DataRow row in table.Rows)
                {
                    if (row["ClassificationLevel"] != DBNull.Value)
                    {
                        max = Math.Max(max, Convert.ToInt32(row["ClassificationLevel"]));
                    }
                }
            }

            return max;
        }
    }
}
