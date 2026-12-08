# Resolve every picked file against the current member's private library before saving.
proc ::app::selected_ticket_files {workspace body ticket_id} {
    set selection [dict getdef $body attachment_ids {}]
    if {$selection eq {}} {return {}}
    if {![dict exists $::app::mount_paths ttrek-web-files@ticketfiles]} {error [package_text ttrek-web-ticket-tracker this_tracker_has_no_attachment_library] {} {APP INPUT}}
    set ids [split $selection ,]
    if {[llength $ids] > 8} {error [package_text ttrek-web-ticket-tracker choose_up_to_8_files_at_a_time] {} {APP INPUT}}
    set group [team group $workspace]
    set audience {}
    if {$group ne {}} {set audience [list $group]}
    set selected {}
    foreach id $ids {
        if {![regexp {^file_[A-Za-z0-9]{27}$} $id]} {
            error [package_text ttrek-web-ticket-tracker pick_the_attachments_from_your_file_library_and_try] {} {APP INPUT}
        }
        if {[dict exists $selected $id]} {continue}
        if {[catch {files get ticketfiles $id {*}$audience} file] || ![dict getdef $file owned 0] ||
            ($group eq {} && [dict get $file visibility] ne "private")} {
            error [package_text ttrek-web-ticket-tracker a_selected_file_is_unavailable_pick_a_file_you] {} {APP INPUT}
        }
        dict set selected $id $file
    }
    if {$ticket_id ne {}} {
        set q [persist db_where [scoped [persist db_select ticket_attachments -columns {file_id}] ticket_attachments] -expr {ticket_id = :ticket}]
        set existing [dict get [persist db_execute [persist db_limit $q 32] -params [dict create workspace $workspace ticket $ticket_id]] rows]
        foreach row $existing {dict unset selected [dict get $row file_id]}
        if {[llength $existing] + [dict size $selected] > 32} {
            error [package_text ttrek-web-ticket-tracker an_issue_can_hold_up_to_32_attachments_remove] {} {APP INPUT}
        }
    }
    return [dict values $selected]
}

# Record validated metadata in the ticket transaction; never publish the original file.
proc ::app::save_ticket_attachments {workspace ticket_id user selected} {
    foreach file $selected {
        set values [dict create public_id [public_id attachment] workspace_id $workspace ticket_id $ticket_id \
            file_id [dict get $file id] uploader_id [dict get $user id] \
            filename [dict get $file filename] size_bytes [dict get $file size]]
        set q [persist db_values [persist db_insert ticket_attachments] $values]
        persist db_execute [persist db_on_conflict $q {ticket_id file_id} {}]
    }
}

# Display a byte count in the most readable unit.
proc ::app::file_size_label {bytes} {
    if {$bytes >= 1048576} {return [format {%.1f MiB} [expr {$bytes / 1048576.0}]]}
    if {$bytes >= 1024} {return [format {%.1f KiB} [expr {$bytes / 1024.0}]]}
    return "$bytes B"
}

# Resolve access from each saved file, including shares from a previous workspace group.
proc ::app::ticket_attachment_nodes {workspace ticket_id user} {
    set q [persist db_select ticket_attachments -expr {ticket_attachments.public_id, ticket_attachments.file_id, ticket_attachments.filename, ticket_attachments.size_bytes, ticket_attachments.uploader_id, team_memberships.display_name}]
    set q [persist db_join $q team_memberships -expr {ticket_attachments.workspace_id = team_memberships.workspace_id AND ticket_attachments.uploader_id = team_memberships.member_id}]
    set q [persist db_where [scoped $q ticket_attachments] -expr {ticket_attachments.ticket_id = :ticket}]
    set q [persist db_limit [persist db_order_by $q -expr {ticket_attachments.id DESC}] 32]
    set nodes {}
    foreach row [dict get [persist db_execute $q -params [dict create workspace $workspace ticket $ticket_id]] rows] {
        set fields [string_fields $row {public_id filename}]
        dict set fields uploader_name [list S [team_display_name [dict get $row uploader_id] [dict get $row display_name]]]
        set owner [expr {[dict get $row uploader_id] eq [dict get $user id]}]
        set url {}
        dict set fields owned [list BOOL $owner]
        if {[dict exists $::app::mount_paths ttrek-web-files@ticketfiles] && [files has_permission ticketfiles read [dict get $row file_id]]} {
            set url "[package_url ttrek-web-files@ticketfiles /read]/[urlencode [dict get $row file_id]]"
        }
        dict set fields url [list S $url]
        dict set fields size [list S [file_size_label [dict get $row size_bytes]]]
        lappend nodes [list M $fields]
    }
    return $nodes
}

# Let approved staff remove a link from this issue, without deleting the uploader's original.
proc ::app::remove_ticket_attachment {request params user} {
    set scope [workspace_scope $request $user]
    if {$scope eq {}} {return [workspace_denied $request $user]}
    if {![can_edit $scope]} {return [respond 403 [package_text ttrek-web-ticket-tracker viewers_cannot_remove_ticket_attachments]]}
    set workspace [dict get $scope workspace_id]
    if {![csrf verify [dict get $request input body csrf]]} {
        return [respond 403 [package_text ttrek-web-ticket-tracker reload_the_ticket_and_try_again]]
    }
    set ticket_id [dict get $params id]
    set q [persist db_where [scoped [persist db_delete ticket_attachments] ticket_attachments] -expr {ticket_id = :ticket AND public_id = :attachment}]
    set result [persist db_execute $q -params [dict create workspace $workspace ticket $ticket_id attachment [dict get $params attachment]]]
    if {![dict get $result rowcount]} {return [respond 404 [package_text ttrek-web-ticket-tracker attachment_not_found_on_this_issue]]}
    set url [workspace_url $workspace [package_url ttrek-web-ticket-tracker "/tickets/[urlencode $ticket_id]"] {saved attachment-removed} {saved}]
    redirect "$url#attachments"
}
