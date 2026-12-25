namespace eval ::ttrek::web::tracker {}

proc ::ttrek::web::tracker::safe_interp_ticket_tracker {prefix member services operation args} {
    if {$operation ni {create-workspace list-workspaces list-issues get assign move}} {throw {TTREK DATA 422} "Unknown ticket tracker operation."}
    if {$member eq {} || ![dict exists $services workspace]} {throw {TTREK DATA 403} "Ticket access required."}
    tailcall {*}[dict get $services workspace] $operation {*}$args
}
package provide ttrek-web-ticket-tracker::handler 1.0
