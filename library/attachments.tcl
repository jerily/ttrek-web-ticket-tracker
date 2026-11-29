# Resolve every picked file against the current member's private library before saving.
proc ::app::selected_ticket_files {workspace body ticket_id} {
    set selection [dict getdef $body attachment_ids {}]
    if {$selection eq {}} {return {}}
    if {![dict exists $::app::mount_paths ttrek-web-files@ticketfiles]} {error {This tracker has no attachment library.} {} {APP INPUT}}
    set ids [split $selection ,]
    if {[llength $ids] > 8} {error {Choose up to 8 files at a time.} {} {APP INPUT}}
    set selected {}
    foreach id $ids {
        if {![regexp {^file_[A-Za-z0-9]{27}$} $id]} {
            error {Pick the attachments from your file library and try again.} {} {APP INPUT}
        }
        if {[dict exists $selected $id]} {continue}
        if {[catch {files get ticketfiles $id} file] || ![dict exists $file id]} {
            error {A selected file is unavailable. Pick a file you own and try again.} {} {APP INPUT}
        }
        dict set selected $id $file
    }
    if {$ticket_id ne {}} {
        set q [persist db_where [scoped [persist db_select ticket_attachments -columns {file_id}] ticket_attachments] -expr {ticket_id = :ticket}]
        set existing [dict get [persist db_execute [persist db_limit $q 32] -params [dict create workspace $workspace ticket $ticket_id]] rows]
        foreach row $existing {dict unset selected [dict get $row file_id]}
        if {[llength $existing] + [dict size $selected] > 32} {
            error {An issue can hold up to 32 attachments. Remove a link before adding more.} {} {APP INPUT}
        }
    }
    return [dict values $selected]
}

# Record validated metadata in the ticket transaction; never publish the original file.
proc ::app::save_ticket_attachments {workspace ticket_id user selected} {
    set name [dict getdef $user display_name {}]
    if {$name eq {}} {set name {Staff member}}
    foreach file $selected {
        set values [dict create public_id [public_id attachment] workspace_id $workspace ticket_id $ticket_id \
            file_id [dict get $file id] uploader_id [dict get $user id] uploader_name $name \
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

# Show staff the linked files, with an open link only for a file's owner.
proc ::app::ticket_attachment_nodes {workspace ticket_id user} {
    set q [persist db_where [scoped [persist db_select ticket_attachments] ticket_attachments] -expr {ticket_id = :ticket}]
    set q [persist db_limit [persist db_order_by $q -expr {id DESC}] 32]
    set nodes {}
    foreach row [dict get [persist db_execute $q -params [dict create workspace $workspace ticket $ticket_id]] rows] {
        set fields [string_fields $row {public_id filename uploader_name}]
        set owner [expr {[dict get $row uploader_id] eq [dict get $user id]}]
        set url {}
        if {$owner && [dict exists $::app::mount_paths ttrek-web-files@ticketfiles]} {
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
    if {![can_edit $scope]} {return [respond 403 {Viewers cannot remove ticket attachments.}]}
    set workspace [dict get $scope workspace_id]
    if {![csrf verify [dict get $request input body csrf]]} {
        return [respond 403 {Reload the ticket and try again.}]
    }
    set ticket_id [dict get $params id]
    set q [persist db_where [scoped [persist db_delete ticket_attachments] ticket_attachments] -expr {ticket_id = :ticket AND public_id = :attachment}]
    set result [persist db_execute $q -params [dict create workspace $workspace ticket $ticket_id attachment [dict get $params attachment]]]
    if {![dict get $result rowcount]} {return [respond 404 {Attachment not found on this issue.}]}
    set url [workspace_url $workspace [package_url ttrek-web-ticket-tracker "/tickets/[urlencode $ticket_id]"] {saved attachment-removed} {saved}]
    redirect "$url#attachments"
}
