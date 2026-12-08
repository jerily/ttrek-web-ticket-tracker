# Describe the five persistent status values in board order.
proc ::app::stages {} {
    return [list [list new [package_text ttrek-web-ticket-tracker new] inbox [package_text ttrek-web-ticket-tracker nothing_in_intake_yet]] \
            [list triaged [package_text ttrek-web-ticket-tracker triaged] list-checks [package_text ttrek-web-ticket-tracker no_tickets_triaged_yet]] \
            [list in_progress [package_text ttrek-web-ticket-tracker in_progress] wrench [package_text ttrek-web-ticket-tracker no_repairs_in_progress]] \
            [list waiting [package_text ttrek-web-ticket-tracker waiting] pause [package_text ttrek-web-ticket-tracker nothing_on_hold]] \
            [list resolved [package_text ttrek-web-ticket-tracker resolved] circle-check [package_text ttrek-web-ticket-tracker no_resolved_tickets_yet]]]
}

# Return a human-readable label for a stored status.
proc ::app::status_label {status} {
    foreach stage [stages] {
        if {[lindex $stage 0] eq $status} {return [lindex $stage 1]}
    }
    return $status
}

# Provide stage options to select controls.
proc ::app::stage_nodes {} {
    set nodes {}
    foreach stage [stages] {
        lassign $stage id label
        lappend nodes [list M [dict create id [list S $id] label [list S $label]]]
    }
    return [list L $nodes]
}

# Display a number of estimated minutes as a compact duration.
proc ::app::duration_label {minutes} {
    set hours [expr {$minutes / 60}]
    set minute [expr {$minutes % 60}]
    if {$hours == 0} {return "${minute}m"}
    if {$minute == 0} {return "${hours}h"}
    return "${hours}h ${minute}m"
}

# Select a ticket or directory row by identifier within the authorized workspace.
proc ::app::find_row {table workspace id} {
    if {$id eq {}} {return {}}
    set q [persist db_where [scoped [persist db_select $table] $table] -expr {public_id = :id}]
    return [lindex [dict get [persist db_execute $q -params [dict create workspace $workspace id $id]] rows] 0]
}

# Bind values for a write; explicit blank optional fields become SQL NULL.
proc ::app::write_values {q values nullable} {
    set expressions {}
    dict for {key val} $values {
        if {$val eq {} && $key in $nullable} {
            dict set expressions $key [persist db_null]
        } elseif {$key in {active priority revision estimate_minutes suspended coupon_days}} {
            dict set expressions $key [persist db_value $val -type integer]
        } else {
            dict set expressions $key [persist db_value $val -type text]
        }
    }
    return [persist db_values $q $expressions -expressions]
}

# Keep the current selection even when a member or category has been removed.
proc ::app::option_nodes {table workspace selected} {
    set order {active DESC, name ASC, id ASC}
    if {$table eq "team_memberships"} {set order {active DESC, display_name ASC, id ASC}}
    set q [persist db_where [scoped [persist db_select $table] $table] -expr {active = 1 OR public_id = :selected}]
    set q [persist db_limit [persist db_order_by $q -expr $order] 100]
    set rows [dict get [persist db_execute $q -params [dict create workspace $workspace selected $selected]] rows]
    if {$selected ne {} && $selected ni [lmap row $rows {dict get $row public_id}]} {
        set row [find_row $table $workspace $selected]
        if {$row ne {}} {lappend rows $row}
    }
    set names {}
    if {$table eq "team_memberships"} {
        set names [team_member_names $rows]
    }
    set nodes {}
    foreach row $rows {
        if {$table eq "team_memberships"} {
            set name [dict get $names [dict get $row member_id]]
        } else {
            set name [dict get $row name]
        }
        if {![dict get $row active]} {append name { (removed)}}
        lappend nodes [list M [dict create id [list S [dict get $row public_id]] name [list S $name]]]
    }
    return [list L $nodes]
}

# Define the compact ticket projection shared by the board, finder, and planner.
proc ::app::ticket_query {} {
    set q [persist db_select tickets -expr {
        tickets.id, tickets.support_id, tickets.public_id, tickets.title, tickets.asset, tickets.customer,
        tickets.status, tickets.priority, tickets.category_id, tickets.assignee_id,
        tickets.estimate_start, tickets.estimate_minutes, tickets.revision,
        categories.name AS category_name, categories.active AS category_active,
        team_memberships.member_id AS assignee_account, team_memberships.display_name AS assignee_name, team_memberships.active AS assignee_active
    }]
    set q [persist db_join $q categories -expr {tickets.category_id = categories.public_id AND tickets.workspace_id = categories.workspace_id} -type left]
    return [persist db_join $q team_memberships -expr {tickets.assignee_id = team_memberships.public_id AND tickets.workspace_id = team_memberships.workspace_id} -type left]
}

# Apply bound status, category, and assignee filters to a ticket query.
proc ::app::ticket_filters {q workspace filters} {
    set q [scoped $q tickets]
    set bindings [dict create workspace $workspace]
    foreach {key clause} {status {tickets.status = :status} category {tickets.category_id = :category} assignee {tickets.assignee_id = :assignee}} {
        set value [dict getdef $filters $key {}]
        if {$value ne {}} {
            set q [persist db_where $q -expr $clause]
            dict set bindings $key $value
        }
    }
    return [list $q $bindings]
}

# Convert a ticket's compact projection into a reusable display node.
proc ::app::ticket_node {row {now {}}} {
    set status [dict get $row status]
    set priority [dict get $row priority]
    set estimate [dict getdef $row estimate_start {}]
    set minutes [dict getdef $row estimate_minutes {}]
    set assignee [team_display_name [dict getdef $row assignee_account {}] [dict getdef $row assignee_name {}]]
    dict set row assignee_name $assignee
    set fields [string_fields $row {public_id title asset customer status category_id assignee_id estimate_start category_name assignee_name}]
    set category [dict getdef $row category_name {}]
    dict set fields reference [list S [dict get $row support_id]]
    dict set fields status_label [list S [status_label $status]]
    dict set fields priority [list N $priority]
    dict set fields priority_label [list S [package_text ttrek-web-ticket-tracker [lindex {{} low normal high urgent} $priority]]]
    dict set fields revision [list N [dict get $row revision]]
    dict set fields initials [list S [initials $assignee]]
    dict set fields removed_assignee [list BOOL [expr {$assignee ne {} && ![dict getdef $row assignee_active 1]}]]
    dict set fields removed_category [list BOOL [expr {$category ne {} && ![dict getdef $row category_active 1]}]]
    dict set fields estimate_label {S {}}
    dict set fields time_start {S {}}
    dict set fields time_end {S {}}
    dict set fields duration {S {}}
    dict set fields overdue {BOOL 0}
    if {$estimate ne {}} {
        set start [string range $estimate 11 15]
        dict set fields time_start [list S $start]
        dict set fields estimate_label [list S "[day_label [string range $estimate 0 9]] · $start UTC"]
        dict set fields overdue [list BOOL [expr {$now ne {} && $status ne {resolved} && [string compare $estimate $now] < 0}]]
        if {$minutes ne {}} {
            # Compute the display end time without crossing the supported date range.
            scan $start %d:%d hour minute
            set end [expr {$hour * 60 + $minute + $minutes}]
            set label [format {%02d:%02d} [expr {($end / 60) % 24}] [expr {$end % 60}]]
            if {$end >= 1440} {append label { (+1 day)}}
            dict set fields time_end [list S $label]
            dict set fields duration [list S [duration_label $minutes]]
        }
    }
    return [list M $fields]
}
