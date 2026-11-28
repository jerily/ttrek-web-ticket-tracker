# ttrek-web-ticket-tracker

A private collection of safe Tcl handlers, templates, OpenAPI operations and tpersist tables for scoped ticket tracking. Load the package in a trusted launcher and compose resources from `$::ttrek::web::tracker::root`. See Example SAAS for the board, ticket, search, day plan, assignments and directory routes.

The application supplies workspace authorization (`workspace_scope`, `workspace_denied`, `owner_scope`, `owner_denied`, `can_edit`), workspace URLs, and common page fields. The tracker uses the team membership directory for assignments and a private file mount named `ticketfiles` at `/issue-files` for attachments. Supply a `base.jinja` layout with a content block. Apply `sql/workshop.json` and the team schema before dispatch; writable handlers run in one database transaction.

Ticket references use a per-workspace counter. Updates and board moves check the submitted revision. Removing a member or category preserves earlier tickets. Full-text searches, day plans and historical assignments are scoped to the authorized workspace.
