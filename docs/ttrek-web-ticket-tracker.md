# Ticket tracker commands

Mount accounts, team, and ticket tracker. The host supplies the acting member. Workspace IDs, ticket public IDs, and personnel public IDs identify different records.

## ticket_tracker create-workspace name csrf

Call from a signed-in POST with the form’s submitted CSRF token. Returns the new workspace’s public ID. The name is trimmed and must contain 1–80 characters. Repeating a name for the same owner returns the original ID. The request transaction stores the named workspace, enrolls the owner through team and creates the owner’s personnel entry. Pass the ID to `team membership`, `ticket_tracker list-issues` or the mounted board’s `team` query parameter. The application supplies the creation form and route.

## ticket_tracker list-workspaces ?page?

Returns a dictionary with `workspaces` and `next_page`. Each workspace has `workspace_id`, `name`, and the caller’s `role`. An empty `next_page` ends the listing. Each page checks up to ten active memberships against the app’s workspace access policy. The first page also includes the legacy board if the caller can open it.

## ticket_tracker list-issues workspace ?page?

Returns up to 20 tickets ordered by newest database ID. Each row includes `public_id`, `title`, `status`, `assignee_id`, and `revision`. Page numbering starts at 1.

## ticket_tracker get workspace ticket

Returns the ticket row, including its current revision. The workspace scope callback controls reads.

## ticket_tracker assign workspace ticket personnel revision

Assigns the ticket to an active technician in that workspace. Pass an empty personnel ID to clear the assignment. A successful write returns the new revision.

## ticket_tracker move workspace ticket status revision

Moves the ticket to `new`, `triaged`, `in_progress`, `waiting`, or `resolved`. Returns the new revision. Both writes require an authenticated writable POST and the app’s `can_edit` permission. An inaccessible workspace raises 403, a missing ticket 404, an invalid selection 422, and a stale revision 409. Pass the revision the editor originally saw.

```tcl
set result [ticket_tracker list-workspaces]
foreach workspace [dict get $result workspaces] {
    set issues [ticket_tracker list-issues [dict get $workspace workspace_id]]
}

set nextRevision [ticket_tracker assign $workspace $ticketId $personnelId $displayedRevision]
```
