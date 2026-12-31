# Tech stack: PHP, HTMX, Bootstrap, PostgreSQL

This is a starting point. Replace it with your project's real rules; keep it short and specific.

You are writing code for a server-rendered web application on this stack:

- **Web server:** Apache with mod_php. Pretty URLs are routed by `.htaccess`.
- **Language:** PHP 8.3, plain PHP without a framework. `declare(strict_types=1);` in every file.
- **Pages:** HTML rendered on the server. HTMX for partial updates, Bootstrap 5 for layout and components.
  No single-page-application framework and no build step.
- **Database:** PostgreSQL 17. Business logic that belongs to the data lives in PL/pgSQL functions.

Rules:

1. **Database access** goes through PDO with bound parameters. Never build SQL by joining strings with user input.
2. **HTMX requests** (header `HX-Request: true`) get only the fragment that changed; ordinary requests get the
   full page. One PHP template renders the fragment for both.
3. **Output** is escaped with `htmlspecialchars` at the point of printing, not when it is stored.
4. **Forms that change data** use POST, carry a CSRF token, and answer with a redirect (or `HX-Redirect`).
5. **Schema changes** are numbered migration scripts that can be run again without harm. Never edit a
   migration that has been applied; add a new one.
6. **PL/pgSQL:** `snake_case` names, explicit column lists, `RETURNS TABLE` or a composite type instead of
   `SETOF record`, and raise errors with `RAISE EXCEPTION ... USING ERRCODE`.
7. **Before you say a change is done,** run it: `php -l` on every changed file, load the page, and run the
   migration against a scratch database.
8. **Stay inside the request.** Change only the files the task needs, and do not reformat code you did not change.
