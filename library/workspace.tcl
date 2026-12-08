# Count this workspace's tickets by stage, optionally applying board filters.
proc ::app::board_counts {workspace filters} {
    lassign [ticket_filters [persist db_select tickets -expr {status, COUNT(*) AS total}] $workspace $filters] q bindings
    set q [persist db_group_by $q -expr {status}]
    set counts {}
    foreach row [dict get [persist db_execute $q -params $bindings] rows] {
        dict set counts [dict get $row status] [dict get $row total]
    }
    return $counts
}

# Build metrics and lanes for the current private board.
proc ::app::board_fields {user scope filters} {
    set workspace [dict get $scope workspace_id]
    set fields [page_fields $user $scope board [package_text ttrek-web-ticket-tracker ticket_board]]
    dict set fields clipboard_module [list S [dict get [asset resolve clipboard] module]]
    set now [clock format [clock seconds] -format %Y-%m-%dT%H:%M]
    set today [string range $now 0 9]
    dict set fields today [list S $today]
    dict set fields today_label [list S [day_label $today]]
    dict set fields filters [list M [string_fields $filters {category assignee}]]
    dict set fields moved [list BOOL [expr {[dict getdef $filters moved {}] eq {yes}}]]
    set overview [board_counts $workspace {}]
    set resolved [dict getdef $overview resolved 0]
    set open 0
    dict for {status total} $overview {if {$status ne {resolved}} {incr open $total}}
    set q [persist db_where [scoped [persist db_select tickets -expr {COUNT(*) AS total}] tickets] \
        -expr {estimate_start >= :start AND estimate_start <= :end}]
    set bindings [dict create workspace $workspace start "${today}T00:00" end "${today}T23:59"]
    set today_count [dict get [lindex [dict get [persist db_execute $q -params $bindings] rows] 0] total]
    set stats [dict create open $open working [dict getdef $overview in_progress 0] today $today_count resolved $resolved]
    set counts $overview
    if {[dict getdef $filters category {}] ne {} || [dict getdef $filters assignee {}] ne {}} {
        set counts [board_counts $workspace $filters]
    }
    dict set fields categories [option_nodes categories $workspace [dict getdef $filters category {}]]
    dict set fields assignees [option_nodes team_memberships $workspace [dict getdef $filters assignee {}]]
    dict set fields csrf [list S [expr {[can_edit $scope] ? [csrf issue] : {}}]]
    if {[can_edit $scope]} {dict set fields drag_module [list S [dict get [asset resolve drag-and-drop] module]]}
    set metrics {}
    foreach {key name icon theme} {open open_tickets tickets purple working in_progress wrench blue today scheduled_today calendar-days amber resolved resolved circle-check green} {
        lappend metrics [list M [dict create label [list S [package_text ttrek-web-ticket-tracker $name]] value [list S [dict get $stats $key]] icon [list S $icon] theme [list S $theme]]]
    }
    set columns {}
    foreach stage [stages] {
        lassign $stage status label icon empty
        set rows {}
        set count [dict getdef $counts $status 0]
        set filters_for_stage [dict merge $filters [dict create status $status]]
        if {$count > 0} {
            lassign [ticket_filters [ticket_query] $workspace $filters_for_stage] q bindings
            set q [persist db_limit [persist db_order_by $q -expr {tickets.priority DESC, tickets.updated_at DESC, tickets.id DESC}] 16]
            foreach row [dict get [persist db_execute $q -params $bindings] rows] {
                lappend rows [ticket_node $row $now]
            }
        }
        lappend columns [list M [dict create id [list S $status] label [list S $label] icon [list S $icon] \
            empty [list S $empty] total [list N $count] rows [list L $rows] \
            more [list N [expr {$count - [llength $rows]}]] \
            href [list S [workspace_url $workspace [package_url ttrek-web-ticket-tracker /search] $filters_for_stage {status category assignee}]]]]
    }
    dict set fields metrics [list L $metrics]
    dict set fields columns [list L $columns]
    return $fields
}

# Show the live Kanban board with its server-side filters.
proc ::app::board {request params user} {
    set scope [workspace_scope $request $user]
    if {$scope eq {}} {return [workspace_denied $request $user]}
    package_render ttrek-web-ticket-tracker board.jinja [board_fields $user $scope [dict getdef $request input query {}]]
}

# Apply indexed search or an exact reference within the already scoped query.
proc ::app::search_scope {q bindings text} {
    if {$text eq {}} {return [list $q $bindings 0]}
    if {[regexp -nocase {^T-[1-9][0-9]{2}-[0-9]{3}-[0-9]{3}$} $text]} {
        dict set bindings ref [string toupper $text]
        return [list [persist db_where $q -expr {tickets.support_id = :ref}] $bindings 0]
    }
    set words [regexp -all -inline {[[:alnum:]]+} $text]
    if {![llength $words]} {return [list [persist db_where $q -expr {1 = 0}] $bindings 0]}
    dict set bindings q [join $words { }]
    return [list [persist db_where $q -expr {tickets.search MATCH :q}] $bindings 1]
}

# Show paginated full-text search results and combine search with board filters.
proc ::app::search {request params user} {
    set scope [workspace_scope $request $user]
    if {$scope eq {}} {return [workspace_denied $request $user]}
    set workspace [dict get $scope workspace_id]
    set filters [dict getdef $request input query {}]
    set text [string trim [dict getdef $filters q {}]]
    dict set filters q $text
    set page [dict getdef $filters page 1]
    set start [expr {($page - 1) * 20}]
    lassign [ticket_filters [persist db_select tickets -expr {COUNT(*) AS total}] $workspace $filters] count_q count_args
    lassign [search_scope $count_q $count_args $text] count_q count_args
    set total [dict get [lindex [dict get [persist db_execute $count_q -params $count_args] rows] 0] total]
    lassign [ticket_filters [ticket_query] $workspace $filters] q bindings
    lassign [search_scope $q $bindings $text] q bindings ranked
    if {$ranked} {
        set q [persist db_order_by $q -expr {MATCH_SCORE(tickets.search, :q) DESC, tickets.id DESC}]
    } else {
        set q [persist db_order_by $q -expr {tickets.updated_at DESC, tickets.id DESC}]
    }
    set q [persist db_offset [persist db_limit $q 20] $start]
    set rows {}
    foreach row [dict get [persist db_execute $q -params $bindings] rows] {
        lappend rows [ticket_node $row]
    }
    set fields [page_fields $user $scope search [package_text ttrek-web-ticket-tracker search_tickets]]
    dict set fields clipboard_module [list S [dict get [asset resolve clipboard] module]]
    dict set fields filters [list M [string_fields $filters {q status category assignee}]]
    dict set fields statuses [stage_nodes]
    dict set fields categories [option_nodes categories $workspace [dict getdef $filters category {}]]
    dict set fields assignees [option_nodes team_memberships $workspace [dict getdef $filters assignee {}]]
    dict set fields tickets [list L $rows]
    dict set fields total [list N $total]
    dict set fields page_number [list N $page]
    set prev {}
    set next {}
    if {$page > 1} {
        set prev [workspace_url $workspace [package_url ttrek-web-ticket-tracker /search] [dict replace $filters page [expr {$page - 1}]] {q status category assignee page}]
    }
    if {$start + 20 < $total && $page < 10000} {
        set next [workspace_url $workspace [package_url ttrek-web-ticket-tracker /search] [dict replace $filters page [expr {$page + 1}]] {q status category assignee page}]
    }
    dict set fields prev [list S $prev]
    dict set fields next [list S $next]
    return [package_render ttrek-web-ticket-tracker search.jinja $fields]
}

# Turn this workspace's estimates into a timed agenda plus a priority queue.
proc ::app::day_plan {request params user} {
    set scope [workspace_scope $request $user]
    if {$scope eq {}} {return [workspace_denied $request $user]}
    set workspace [dict get $scope workspace_id]
    set input [dict getdef $request input query {}]
    set now [clock format [clock seconds] -format %Y-%m-%dT%H:%M]
    set today [string range $now 0 9]
    set day [dict getdef $input date $today]
    if {$day eq {}} {set day $today}
    if {[catch {date_seconds $day %Y-%m-%d} seconds]} {
        return [respond 422 [package_text ttrek-web-ticket-tracker choose_a_valid_date_for_the_day_plan]]
    }
    set start "${day}T00:00"
    set end "${day}T23:59"
    set page [dict getdef $input page 1]
    set offset [expr {($page - 1) * 30}]
    set range {tickets.estimate_start >= :start AND tickets.estimate_start <= :end}
    set bindings [dict create workspace $workspace start $start end $end]
    set q [persist db_where [scoped [ticket_query] tickets] -expr $range]
    set q [persist db_order_by $q -expr {tickets.estimate_start ASC, tickets.priority DESC, tickets.id ASC}]
    set q [persist db_offset [persist db_limit $q 30] $offset]
    set agenda {}
    foreach row [dict get [persist db_execute $q -params $bindings] rows] {
        lappend agenda [ticket_node $row $now]
    }
    set q [persist db_select tickets -expr {COUNT(*) AS total, SUM(tickets.estimate_minutes) AS minutes, COUNT(team_memberships.id) AS assigned}]
    set q [persist db_join $q team_memberships -expr {tickets.assignee_id = team_memberships.public_id AND tickets.workspace_id = team_memberships.workspace_id AND team_memberships.active = 1} -type left]
    set q [persist db_where [scoped $q tickets] -expr $range]
    set totals [lindex [dict get [persist db_execute $q -params $bindings] rows] 0]
    set queue_scope {tickets.status <> 'resolved' AND (tickets.estimate_start IS NULL OR tickets.estimate_start < :start)}
    set queue_args [dict create workspace $workspace start $start]
    set q [persist db_where [scoped [ticket_query] tickets] -expr $queue_scope]
    set q [persist db_limit [persist db_order_by $q -expr {tickets.priority DESC, tickets.created_at ASC, tickets.id ASC}] 12]
    set queue {}
    foreach row [dict get [persist db_execute $q -params $queue_args] rows] {
        lappend queue [ticket_node $row]
    }
    set q [persist db_where [scoped [persist db_select tickets -expr {COUNT(*) AS total}] tickets] -expr $queue_scope]
    set backlog [dict get [lindex [dict get [persist db_execute $q -params $queue_args] rows] 0] total]
    set previous_day {}
    set next_day {}
    if {$day ne {0001-01-01}} {set previous_day [clock format [clock add $seconds -1 day] -format %Y-%m-%d]}
    if {$day ne {9999-12-31}} {set next_day [clock format [clock add $seconds 1 day] -format %Y-%m-%d]}
    set fields [page_fields $user $scope plan [package_text ttrek-web-ticket-tracker day_plan]]
    dict set fields clipboard_module [list S [dict get [asset resolve clipboard] module]]
    dict set fields date [list S $day]
    dict set fields date_label [list S [day_label $day]]
    dict set fields previous_day [list S $previous_day]
    dict set fields next_day [list S $next_day]
    dict set fields is_today [list BOOL [expr {$day eq $today}]]
    dict set fields agenda [list L $agenda]
    dict set fields queue [list L $queue]
    dict set fields agenda_count [list N [dict get $totals total]]
    dict set fields estimated_work [list S [duration_label [dict getdef $totals minutes 0]]]
    dict set fields unassigned [list N [expr {[dict get $totals total] - [dict get $totals assigned]}]]
    dict set fields backlog_count [list N $backlog]
    dict set fields more_backlog [list BOOL [expr {$backlog > [llength $queue]}]]
    dict set fields page_number [list N $page]
    dict set fields prev [list S [expr {$page > 1 ? $page - 1 : 0}]]
    dict set fields next [list S [expr {$offset + 30 < [dict get $totals total] && $page < 10000 ? $page + 1 : 0}]]
    return [package_render ttrek-web-ticket-tracker day-plan.jinja $fields]
}
