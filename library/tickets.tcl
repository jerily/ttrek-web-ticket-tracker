# Render intake or the full edit form, including current and historical choices.
proc ::app::ticket_form {row user scope options} {
    set workspace [dict get $scope workspace_id]
    set editing [dict exists $row public_id]
    set reference {}
    set plan_label {}
    set plan [dict getdef $options plan {}]
    if {$editing && $plan ne {}} {
        set existing [dict getdef $row estimate_start {}]
        if {[string range $existing 0 9] ne $plan} {
            dict set row estimate_start "${plan}T09:00"
            set plan_label [day_label $plan]
        }
    }
    set fields [string_fields $row {title description customer asset work_notes status category_id assignee_id estimate_start estimate_minutes public_id}]
    dict set fields priority [list N [dict get $row priority]]
    dict set fields revision [list N [dict getdef $row revision 1]]
    if {$editing} {set reference [ticket_reference $row]}
    set title [expr {$editing ? $reference : {New Ticket}}]
    set action [package_url ttrek-web-ticket-tracker /tickets]
    if {$editing} {append action / [urlencode [dict get $row public_id]]}
    set notice {}
    switch -- [dict getdef $options saved {}] {
        created {set notice {Ticket created. It’s now on the board.}}
        updated {set notice {Changes saved. The board and day plan are up to date.}}
    }
    set page [page_fields $user $scope ticket $title]
    dict set page editing [list BOOL $editing]
    dict set page reference [list S $reference]
    dict set page action [list S $action]
    dict set page ticket [list M $fields]
    dict set page statuses [stage_nodes]
    dict set page categories [option_nodes categories $workspace [dict getdef $row category_id {}]]
    dict set page personnel [option_nodes personnel $workspace [dict getdef $row assignee_id {}]]
    dict set page csrf [list S [csrf issue]]
    dict set page notice [list S $notice]
    dict set page plan_label [list S $plan_label]
    set created [dict getdef $row created_at {}]
    dict set page created_day [list S [string range $created 0 9]]
    dict set page created_label [list S [expr {$created ne {} ? [day_label [string range $created 0 9]] : {}}]]
    set attachments {}
    if {$editing} {set attachments [ticket_attachment_nodes $workspace [dict get $row public_id] $user]}
    dict set page attachments [list L $attachments]
    dict set page attachment_removed [list BOOL [expr {[dict getdef $options saved {}] eq {attachment-removed}}]]
    set file_limit [expr {min(8, 32 - [llength $attachments])}]
    if {![dict exists $::app::mount_paths ttrek-web-files@ticketfiles]} {set file_limit 0}
    dict set page file_limit [list N $file_limit]
    if {$file_limit == 0} {return [package_render ticket.jinja $page]}
    set plan [widget collect {files_ticketfiles/picker {visibility private mode both multiple true name attachment_ids} issue_files}]
    return [package_render ticket.jinja $page -widgets $plan]
}

# Show blank intake fields with starting status and priority.
proc ::app::new_ticket {request params user} {
    set scope [workspace_scope $request $user]
    if {$scope eq {}} {return [workspace_denied $request $user]}
    if {![can_edit $scope]} {return [respond 403 {Viewers cannot create tickets.}]}
    ticket_form [dict create status new priority 2] $user $scope {}
}

# Show a viewer the issue and linked filenames without exposing mutation controls.
proc ::app::read_ticket {row user scope} {
    set workspace [dict get $scope workspace_id]
    set category [find_row categories $workspace [dict getdef $row category_id {}]]
    set person [find_row personnel $workspace [dict getdef $row assignee_id {}]]
    dict set row category_name [dict getdef $category name {}]
    dict set row assignee_name [dict getdef $person name {}]
    dict set row category_active [dict getdef $category active 1]
    dict set row assignee_active [dict getdef $person active 1]
    set detail [dict merge [lindex [ticket_node $row] 1] [string_fields $row {description work_notes}]]
    set fields [page_fields $user $scope ticket [ticket_reference $row]]
    dict set fields ticket [list M $detail]
    dict set fields attachments [list L [ticket_attachment_nodes $workspace [dict get $row public_id] $user]]
    dict set fields editing {BOOL 1}
    dict set fields attachment_removed {BOOL 0}
    return [package_render ticket-read.jinja $fields]
}

# Show the requested ticket, optionally prefilling a date from the day plan.
proc ::app::ticket {request params user} {
    set scope [workspace_scope $request $user]
    if {$scope eq {}} {return [workspace_denied $request $user]}
    set row [find_row tickets [dict get $scope workspace_id] [dict get $params id]]
    if {$row eq {}} {return [respond 404 {Ticket not found.}]}
    if {![can_edit $scope]} {return [read_ticket $row $user $scope]}
    set options [dict getdef $request input query {}]
    set plan [dict getdef $options plan {}]
    if {$plan ne {} && [catch {date_seconds $plan %Y-%m-%d}]} {
        return [respond 422 {Choose a valid planning date.}]
    }
    ticket_form $row $user $scope $options
}

# Validate editable fields and check that new associations are available.
proc ::app::ticket_values {workspace body existing} {
    set values {}
    foreach key {title description customer asset work_notes status priority category_id assignee_id estimate_start estimate_minutes} {
        dict set values $key [string trim [dict getdef $body $key {}]]
    }
    if {[dict get $values title] eq {} || [dict get $values description] eq {}} {
        error {Enter both an issue title and a description.} {} {APP INPUT}
    }
    foreach {key table message} {category_id categories {Choose an active category.} assignee_id personnel {Choose an active technician.}} {
        set id [dict get $values $key]
        if {$id ne {} && $id ne [dict getdef $existing $key {}]} {
            set choice [find_row $table $workspace $id]
            if {$choice eq {} || ![dict get $choice active]} {error $message {} {APP INPUT}}
        }
    }
    set start [dict get $values estimate_start]
    if {$start ne {} && [catch {date_seconds $start %Y-%m-%dT%H:%M}]} {
        error {Enter a valid estimated start time (UTC).} {} {APP INPUT}
    }
    set duration [dict get $values estimate_minutes]
    if {$duration ne {}} {
        if {$start eq {}} {error {Set an estimated start time before entering a duration.} {} {APP INPUT}}
        if {![regexp {^[0-9]{1,4}$} $duration] || [scan $duration %d minutes] != 1 || $minutes < 5 || $minutes > 1440} {
            error {Enter a duration from 5 to 1,440 minutes.} {} {APP INPUT}
        }
        dict set values estimate_minutes $minutes
    }
    dict set values updated_at [clock format [clock seconds] -format %Y-%m-%dT%H:%M:%S]
    return $values
}

# Store a real intake record in the shared queue.
proc ::app::create_ticket {request params user} {
    set scope [workspace_scope $request $user]
    if {$scope eq {}} {return [workspace_denied $request $user]}
    if {![can_edit $scope]} {return [respond 403 {Viewers cannot create tickets.}]}
    set workspace [dict get $scope workspace_id]
    set body [dict get $request input body]
    if {![csrf verify [dict get $body csrf]]} {
        return [respond 403 {Reload the form and try again.}]
    }
    if {[catch {
        set values [ticket_values $workspace $body {}]
        set attachments [selected_ticket_files $workspace $body {}]
    } message options]} {
        if {[dict get $options -errorcode] eq {APP INPUT}} {return [respond 422 $message]}
        return -options $options $message
    }
    set id [public_id ticket]
    dict set values public_id $id
    dict set values workspace_id $workspace
    if {$workspace ne {legacy}} {
        dict set values workspace_number [persist db_increment workspace_counters [dict create workspace_id $workspace] ticket_number]
    }
    dict set values created_at [dict get $values updated_at]
    persist db_execute [write_values [persist db_insert tickets] $values {category_id assignee_id estimate_start estimate_minutes}]
    save_ticket_attachments $workspace $id $user $attachments
    redirect [workspace_url $workspace [package_url ttrek-web-ticket-tracker "/tickets/[urlencode $id]"] {saved created} {saved}]
}

# Update the shared ticket only if its displayed revision is still current.
proc ::app::save_ticket {request params user} {
    set scope [workspace_scope $request $user]
    if {$scope eq {}} {return [workspace_denied $request $user]}
    if {![can_edit $scope]} {return [respond 403 {Viewers cannot edit tickets.}]}
    set workspace [dict get $scope workspace_id]
    set body [dict get $request input body]
    if {![csrf verify [dict get $body csrf]]} {
        return [respond 403 {Reload the form and try again.}]
    }
    set id [dict get $params id]
    set row [find_row tickets $workspace $id]
    if {$row eq {}} {return [respond 404 {Ticket not found.}]}
    if {[catch {
        set values [ticket_values $workspace $body $row]
        set attachments [selected_ticket_files $workspace $body $id]
    } message options]} {
        if {[dict get $options -errorcode] eq {APP INPUT}} {return [respond 422 $message]}
        return -options $options $message
    }
    set revision [dict get $body revision]
    dict set values revision [expr {$revision + 1}]
    set q [write_values [persist db_update tickets] $values {category_id assignee_id estimate_start estimate_minutes}]
    set q [persist db_where [scoped $q tickets] -expr {public_id = :id AND revision = :revision}]
    set result [persist db_execute $q -params [dict create workspace $workspace id $id revision $revision]]
    if {![dict get $result rowcount]} {
        return [respond 409 {This ticket changed while you were editing it. Reopen the ticket and try again.}]
    }
    save_ticket_attachments $workspace $id $user $attachments
    redirect [workspace_url $workspace [package_url ttrek-web-ticket-tracker "/tickets/[urlencode $id]"] {saved updated} {saved}]
}

# Move only the status, without overwriting other staff edits.
proc ::app::move_ticket {request params user} {
    set scope [workspace_scope $request $user]
    if {$scope eq {}} {return [workspace_denied $request $user]}
    if {![can_edit $scope]} {return [respond 403 {Viewers cannot move tickets.}]}
    set workspace [dict get $scope workspace_id]
    set body [dict get $request input body]
    if {![csrf verify [dict get $body csrf]]} {
        return [respond 403 {Reload the board and try again.}]
    }
    set id [dict get $params id]
    set row [find_row tickets $workspace $id]
    if {$row eq {}} {return [respond 404 {Ticket not found.}]}
    set revision [dict get $body revision]
    set values [dict create status [dict get $body status] revision [expr {$revision + 1}] \
        updated_at [clock format [clock seconds] -format %Y-%m-%dT%H:%M:%S]]
    set q [write_values [persist db_update tickets] $values {}]
    set q [persist db_where [scoped $q tickets] -expr {public_id = :id AND revision = :revision}]
    set result [persist db_execute $q -params [dict create workspace $workspace id $id revision $revision]]
    if {![dict get $result rowcount]} {
        return [respond 409 {This ticket changed after you opened the board. Refresh the board and try again.}]
    }
    dict set body moved yes
    redirect [workspace_url $workspace [package_url ttrek-web-ticket-tracker /board] $body {category assignee moved}]
}

# Resolve a workspace through the application's route policy, including a default legacy board.
proc ::app::tracker_scope {request user workspace} {
    dict set request input query team $workspace
    set scope [workspace_scope $request $user]
    if {$workspace eq "legacy" && $scope eq {}} {
        dict unset request input query team
        set scope [workspace_scope $request $user]
    }
    if {[dict getdef $scope workspace_id {}] eq $workspace} {return $scope}
    return {}
}

proc ::app::tracker_page {args} {
    if {![llength $args]} {return 1}
    set page [lindex $args 0]
    if {[llength $args] != 1 || ![string is integer -strict $page] || $page < 1 || $page > 10000} {
        throw {TTREK DATA 422} "Expected a page number from 1 to 10000."
    }
    return $page
}

# Page through the member's active memberships and apply the same policy as opening a board.
proc ::app::tracker_workspaces {request user page} {
    set q [persist db_select team_memberships -columns workspace_id]
    set q [persist db_where $q -expr {member_id = :member AND active = 1 AND workspace_id <> 'legacy'}]
    set q [persist db_order_by $q -expr {id ASC}]
    set q [persist db_offset [persist db_limit $q 11] [expr {($page - 1) * 10}]]
    set candidates [dict get [persist db_execute $q -params [dict create member [dict get $user id]]] rows]
    set ids [lmap row [lrange $candidates 0 9] {dict get $row workspace_id}]
    if {$page == 1} {set ids [linsert $ids 0 legacy]}
    set rows {}
    foreach id $ids {
        set scope [tracker_scope $request $user $id]
        if {$scope ne {}} {
            lappend rows [dict create workspace_id $id name [dict get $scope name] role [dict get $scope role]]
        }
    }
    return [dict create workspaces $rows next_page [expr {[llength $candidates] > 10 ? $page + 1 : {}}]]
}

# Creation is idempotent for a given owner and trimmed name. The caller's
# request transaction also covers membership and the assignment directory.
proc ::app::tracker_create_workspace {request user name token} {
    if {[dict get $request method] ne "POST" || ![csrf verify $token]} {
        throw {TTREK DATA 403} "Creating a workspace requires a verified form submission."
    }
    set name [string trim $name]
    if {$name eq {} || [string length $name] > 80} {throw {TTREK DATA 422} "Enter a workspace name of 1 to 80 characters."}
    set owner [dict get $user id]
    set id [public_id team]
    set values [dict create public_id $id owner_id $owner name $name]
    set insert [persist db_values [persist db_insert tracker_workspaces] $values]
    set inserted [persist db_execute [persist db_on_conflict $insert {owner_id name} {}]]
    if {![dict get $inserted rowcount]} {
        set q [persist db_where [persist db_select tracker_workspaces -columns public_id] -expr {owner_id = :owner AND name = :name}]
        set existing [persist db_execute $q -params [dict create owner $owner name $name]]
        set id [dict get [lindex [dict get $existing rows] 0] public_id]
    }
    enroll_workspace $id $user owner
    return $id
}

# Structured ticket operations share the route's workspace policy and revision guard.
proc ::app::ticket_tracker_command {request user operation args} {
    if {$operation eq "create-workspace"} {
        if {[llength $args] != 2} {throw {TTREK DATA 422} "Expected a workspace name and CSRF token."}
        return [tracker_create_workspace $request $user {*}$args]
    }
    if {$operation eq "list-workspaces"} {
        return [tracker_workspaces $request $user [tracker_page {*}$args]]
    }
    set args [lassign $args workspace]
    if {$workspace eq {}} {throw {TTREK DATA 422} "Expected a workspace ID."}
    set scope [tracker_scope $request $user $workspace]
    if {$scope eq {}} {throw {TTREK DATA 403} "Workspace access required."}
    if {$operation eq "list-issues"} {
        set page [tracker_page {*}$args]
        set q [scoped [ticket_query] tickets]
        set q [persist db_order_by $q -expr {tickets.id DESC}]
        set q [persist db_offset [persist db_limit $q 20] [expr {($page-1)*20}]]
        return [dict get [persist db_execute $q -params [dict create workspace $workspace]] rows]
    }
    lassign $args id value revision
    if {$operation eq "get" && [llength $args] == 1} {
        set row [find_row tickets $workspace $id]
        if {$row eq {}} {throw {TTREK DATA 404} "Ticket not found."}
        return $row
    }
    if {$operation ni {assign move} || [llength $args] != 3 || ![string is integer -strict $revision] || $revision < 0} {
        throw {TTREK DATA 422} "Expected ticket ID, new value and current revision."
    }
    if {[dict getdef $request method {}] ne "POST" || ![can_edit $scope]} {throw {TTREK DATA 403} "Ticket edit access required."}
    if {[find_row tickets $workspace $id] eq {}} {throw {TTREK DATA 404} "Ticket not found."}
    if {$operation eq "assign"} {
        if {$value ne {} && ![dict getdef [find_row personnel $workspace $value] active 0]} {throw {TTREK DATA 422} "Choose an active technician."}
        set values [dict create assignee_id $value]
    } else {
        if {$value ni [lmap stage [stages] {lindex $stage 0}]} {throw {TTREK DATA 422} "Unknown ticket status."}
        set values [dict create status $value]
    }
    dict set values revision [expr {$revision+1}]
    dict set values updated_at [clock format [clock seconds] -format %Y-%m-%dT%H:%M:%S]
    set q [write_values [persist db_update tickets] $values {assignee_id}]
    set q [persist db_where [scoped $q tickets] -expr {public_id = :id AND revision = :revision}]
    if {![dict get [persist db_execute $q -params [dict create workspace $workspace id $id revision $revision]] rowcount]} {
        throw {TTREK DATA 409} "The ticket changed. Reload and try again."
    }
    return [dict get $values revision]
}
