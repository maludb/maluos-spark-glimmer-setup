# Tech stack: PHP, HTMX, Oracle Database 19c

This is a starting point. Replace it with your project's real rules; keep it short and specific.

You are writing code for a server-rendered web application on this stack:

- **Web server:** Apache with PHP on Red Hat Enterprise Linux.
- **Language:** plain PHP without a framework.
- **Pages:** HTML rendered on the server, with HTMX for partial updates. No build step.
- **Database:** Oracle Database 19c. Use only features that exist in 19c.

Rules:

1. **Database access** uses bind variables for every value. Never build SQL by joining strings with user input.
2. **Use the Oracle driver the project already uses** (`oci8` functions or PDO with `pdo_oci`); do not mix them.
3. **Dates and numbers** are passed as bind variables with explicit formats (`TO_DATE(:d, 'YYYY-MM-DD')`), never
   relying on the session's NLS settings. LOBs are read and written through the driver's LOB calls.
4. **Transactions** are explicit: commit once at the end of a unit of work, roll back on any error.
5. **PL/SQL** lives in packages. Paging uses `OFFSET ... FETCH NEXT ... ROWS ONLY`. Keys come from identity
   columns or sequences.
6. **HTMX requests** (header `HX-Request: true`) get only the fragment that changed; ordinary requests get the
   full page.
7. **Output** is escaped with `htmlspecialchars` at the point of printing.
8. **Schema changes** are numbered scripts. Never edit one that has been applied; add a new one.
9. **Before you say a change is done,** run it: `php -l` on every changed file, compile changed packages and
   check `USER_ERRORS`, and load the page.
10. **Stay inside the request.** Change only the files the task needs.
