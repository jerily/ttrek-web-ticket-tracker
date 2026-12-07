# ttrek-web-ticket-tracker

Mount the account, team, and ticket packages in the application’s `app.json`. The tracker manifest declares 18 routes with their methods, access checks and request schemas.

```json
"mounts": [
  {"package": "ttrek-web-user", "prefix": "/user"},
  {"package": "ttrek-web-team", "prefix": "/people"},
  {"package": "ttrek-web-ticket-tracker", "prefix": "/desk"},
  {"package": "ttrek-web-files", "id": "ticketfiles", "prefix": "/uploads"}
]
```

With this configuration a member opens `/desk/board?team=WORKSPACE_ID` and creates an issue at `/desk/tickets/new?team=WORKSPACE_ID`. Use a root prefix to retain `/board` and `/tickets`. The optional `ticketfiles` mount enables private attachments. The tracker gets its file URLs from the configured mount prefix.

The tracker pages inherit the app’s `layout-base.jinja` and include the package’s [default styles](assets/ticket-tracker.css). The rules apply inside `.ttrek-ticket-tracker` in a CSS cascade layer. Ordinary app stylesheet rules take precedence.

The hosted runtime installs the package's safe handlers, templates, schemas and SQL. Standalone launchers call `::ttrek::web::tracker::mount -prefix /desk` for the package root and planned routes. Handlers run in the same scoped database transaction as other application routes.

Call `ticket_tracker create-workspace $name $csrf` from a signed-in POST. The tracker stores the name and owner in `tracker_workspaces` in the app database. Team stores the roster and invitations in that database. Existing membership-only boards keep their original IDs and display their ID by default.

Active team membership controls workspace access. The default edit roles are owner, member, technician and administrator. A viewer may open the board. Applications can override the safe policy procedures documented in `app.json`, including `workspace_scope`, `workspace_denied` and `can_edit`. The default directory hook maintains a personnel entry for each enrolled member. Example SAAS overrides workspace access to account for billing and suspension.

Each ticket stores a permanent reference such as `T-123-456-789` from `support_id tickets -prefix T`. Members can search for the full reference within their workspace. Ticket links use the ticket’s public ID. Updates and board moves check the submitted revision. Removing a member or category preserves earlier tickets. Full-text searches, day plans and historical assignments are scoped to the authorized workspace.

## Generated app handlers

Read the package’s command signatures, permissions, and examples in the [handler command reference](docs/ttrek-web-ticket-tracker.md).

On the board, editors can drag a card by its header grip into another stage or change its status in the ticket editor. Within a stage, tickets appear in priority and update order.
