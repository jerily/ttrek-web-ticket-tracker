# Render a scoped category or personnel directory and its add/edit form.
proc ::app::admin_page {request user scope table} {
    set workspace [dict get $scope workspace_id]
    set legacy [expr {$workspace eq {legacy}}]
    set filters [dict getdef $request input query {}]
    set editing [dict getdef $filters edit {}]
    set row [find_row $table $workspace $editing]
    if {$editing ne {} && ($row eq {} || ![dict get $row active])} {
        return [respond 404 [package_text ttrek-web-ticket-tracker this_entry_is_no_longer_in_the_active_directory]]
    }
    set people [expr {$table eq {personnel}}]
    set heading [expr {$people ? [package_text ttrek-web-ticket-tracker personnel] : [package_text ttrek-web-ticket-tracker categories]}]
    set page [dict getdef $filters page 1]
    set offset [expr {($page - 1) * 20}]
    set bindings [dict create workspace $workspace]
    set q [persist db_where [scoped [persist db_select $table -expr {COUNT(*) AS total}] $table] -expr {active = 1}]
    set total [dict get [lindex [dict get [persist db_execute $q -params $bindings] rows] 0] total]
    if {$people && !$legacy} {
        set q [persist db_select personnel -expr {personnel.public_id, personnel.name, personnel.position, team_memberships.member_id}]
        set q [persist db_join $q team_memberships -expr {personnel.public_id = team_memberships.person_id AND personnel.workspace_id = team_memberships.workspace_id AND team_memberships.active = 1} -type left]
    } else {
        set q [persist db_select $table]
    }
    set q [persist db_where [scoped $q $table] -expr "$table.active = 1"]
    set q [persist db_offset [persist db_limit [persist db_order_by $q -expr "$table.name ASC, $table.id ASC"] 20] $offset]
    set nodes {}
    foreach record [dict get [persist db_execute $q -params $bindings] rows] {
        set fields [string_fields $record {public_id name description position member_id}]
        dict set fields initials [list S [initials [dict get $record name]]]
        lappend nodes [list M $fields]
    }
    set notice {}
    switch -- [dict getdef $filters saved {}] {
        added {set notice [package_text ttrek-web-ticket-tracker entry_added]}
        updated {set notice [package_text ttrek-web-ticket-tracker changes_saved]}
        removed {set notice [package_text ttrek-web-ticket-tracker entry_removed_from_the_active_directory]}
    }
    set fields [page_fields $user $scope admin [expr {$legacy ? [package_text ttrek-web-ticket-tracker admin_console] : $heading}]]
    set root [package_url ttrek-web-ticket-tracker [expr {$legacy ? {/admin} : {/team}}]]
    dict set fields directory [list S $heading]
    dict set fields is_people [list BOOL $people]
    dict set fields destination [list S "$root/$table"]
    dict set fields active_count [list N $total]
    dict set fields entries [list L $nodes]
    dict set fields editing [list BOOL [expr {$row ne {}}]]
    dict set fields linked_member [list BOOL [expr {$people && !$legacy && $editing ne {} && [person_is_linked $workspace $editing]}]]
    dict set fields item [list M [string_fields $row {public_id name description position member_id}]]
    set member [dict getdef $row member_id {}]
    dict set fields legacy_member_format [list BOOL [expr {$member ne {} && ![regexp {^user_[A-Za-z0-9]{27}$} $member]}]]
    dict set fields csrf [list S [csrf issue]]
    dict set fields notice [list S $notice]
    dict set fields page_number [list N $page]
    dict set fields prev [list S [expr {$page > 1 ? $page - 1 : 0}]]
    dict set fields next [list S [expr {$offset + 20 < $total && $page < 10000 ? $page + 1 : 0}]]
    return [package_render ttrek-web-ticket-tracker admin.jinja $fields]
}

# Keep the original category directory behind the site's administrator grant.
proc ::app::categories {request params user} {
    admin_page $request $user [legacy_scope] categories
}

# Keep the original personnel directory behind the site's administrator grant.
proc ::app::personnel {request params user} {
    admin_page $request $user [legacy_scope] personnel
}

# Show the workspace owner's category directory.
proc ::app::team_categories {request params user} {
    set scope [owner_scope $request $user]
    if {$scope eq {}} {return [owner_denied $request $user]}
    admin_page $request $user $scope categories
}

# Show the workspace owner's personnel directory.
proc ::app::team_personnel {request params user} {
    set scope [owner_scope $request $user]
    if {$scope eq {}} {return [owner_denied $request $user]}
    admin_page $request $user $scope personnel
}

# Update only a directory row in the authorized workspace.
proc ::app::update_directory {table workspace id values nullable} {
    set q [persist db_where [scoped [write_values [persist db_update $table] $values $nullable] $table] -expr {public_id = :id}]
    return [persist db_execute $q -params [dict create workspace $workspace id $id]]
}

# Keep directory returns on the active workspace after a mutation.
proc ::app::directory_redirect {workspace table mode} {
    set root [package_url ttrek-web-ticket-tracker [expr {$workspace eq {legacy} ? {/admin} : {/team}}]]
    return [redirect [workspace_url $workspace "$root/$table" [dict create saved $mode] {saved}]]
}

# Within the selected workspace, archive categories without changing historical tickets.
proc ::app::save_scoped_category {request workspace} {
    set body [dict get $request input body]
    if {![csrf verify [dict get $body csrf]]} {return [respond 403 [package_text ttrek-web-ticket-tracker reload_the_form_and_try_again]]}
    set mode [dict get $body mode]
    set id [dict getdef $body item_id {}]
    if {$mode ne {add}} {
        set existing [find_row categories $workspace $id]
        if {$existing eq {} || ![dict get $existing active]} {return [respond 404 [package_text ttrek-web-ticket-tracker category_not_found]]}
    }
    if {$mode eq {remove}} {
        update_directory categories $workspace $id [dict create active 0] {}
        return [directory_redirect $workspace categories removed]
    }
    set name [string trim [dict getdef $body name {}]]
    if {$name eq {}} {return [respond 422 [package_text ttrek-web-ticket-tracker enter_a_category_name]]}
    set key [string tolower $name]
    if {$workspace ne {legacy}} {set key "${workspace}:$key"}
    set q [persist db_where [scoped [persist db_select categories] categories] -expr {name_key = :key}]
    set duplicate [lindex [dict get [persist db_execute $q -params [dict create workspace $workspace key $key]] rows] 0]
    set values [dict create name $name name_key $key description [string trim [dict getdef $body description {}]] active 1]
    if {$mode eq {add}} {
        if {$duplicate eq {}} {
            dict set values public_id [public_id category]
            dict set values workspace_id $workspace
            persist db_execute [write_values [persist db_insert categories] $values {}]
        } elseif {[dict get $duplicate active]} {
            return [respond 409 [package_text ttrek-web-ticket-tracker that_category_already_exists_edit_it_from_the_category]]
        } else {
            update_directory categories $workspace [dict get $duplicate public_id] $values {}
        }
        return [directory_redirect $workspace categories added]
    }
    if {$duplicate ne {} && [dict get $duplicate public_id] ne $id} {
        return [respond 409 [package_text ttrek-web-ticket-tracker that_name_belongs_to_another_category_choose_a_different]]
    }
    update_directory categories $workspace $id $values {}
    return [directory_redirect $workspace categories updated]
}

# Save a category in the original shop only.
proc ::app::save_category {request params user} {
    save_scoped_category $request legacy
}

# Save a category in the requesting owner's workspace only.
proc ::app::save_team_category {request params user} {
    set scope [owner_scope $request $user]
    if {$scope eq {}} {return [owner_denied $request $user]}
    save_scoped_category $request [dict get $scope workspace_id]
}

# Active team membership, not the personnel form, controls access to a workspace.
proc ::app::person_is_linked {workspace person} {
    set q [persist db_where [scoped [persist db_select team_memberships -columns {id}] team_memberships] -expr {person_id = :person AND active = 1}]
    return [expr {[llength [dict get [persist db_execute $q -params [dict create workspace $workspace person $person]] rows]] > 0}]
}

# Save roster details; only the original shop still uses a host-level staff grant.
proc ::app::save_scoped_person {request workspace} {
    set body [dict get $request input body]
    if {![csrf verify [dict get $body csrf]]} {return [respond 403 [package_text ttrek-web-ticket-tracker reload_the_form_and_try_again]]}
    set legacy [expr {$workspace eq {legacy}}]
    set mode [dict get $body mode]
    set id [dict getdef $body item_id {}]
    set old_member {}
    if {$mode ne {add}} {
        set existing [find_row personnel $workspace $id]
        if {$existing eq {} || ![dict get $existing active]} {return [respond 404 [package_text ttrek-web-ticket-tracker person_not_found]]}
        set old_member [dict getdef $existing member_id {}]
    }
    if {$mode eq {remove}} {
        if {!$legacy && [person_is_linked $workspace $id]} {return [respond 409 [package_text ttrek-web-ticket-tracker remove_a_linked_account_from_team_members_instead]]}
        if {$legacy && $old_member ne {}} {accounts remove_group_member staff $old_member}
        update_directory personnel $workspace $id [dict create active 0 member_id {}] {member_id}
        return [directory_redirect $workspace personnel removed]
    }
    set name [string trim [dict getdef $body name {}]]
    if {$name eq {}} {return [respond 422 [package_text ttrek-web-ticket-tracker enter_a_name_for_this_person]]}
    set member [string trim [dict getdef $body member_id {}]]
    if {!$legacy && $member ne {}} {return [respond 422 [package_text ttrek-web-ticket-tracker use_team_members_to_invite_an_account]]}
    if {$legacy && $member ne $old_member} {
        if {$member ne {}} {
            if {![regexp {^user_[A-Za-z0-9]{27}$} $member]} {
                return [respond 422 [package_text ttrek-web-ticket-tracker use_the_account_id_shown_when_the_staff_member]]
            }
            set q [persist db_where [scoped [persist db_select personnel -columns {public_id}] personnel] -expr {member_id = :member}]
            set links [dict get [persist db_execute $q -params [dict create workspace $workspace member $member]] rows]
            if {[llength $links]} {return [respond 409 [package_text ttrek-web-ticket-tracker that_account_is_already_linked_to_another_person]]}
            if {[catch {accounts add_group_member staff $member}]} {
                return [respond 422 [package_text ttrek-web-ticket-tracker could_not_link_that_account_ask_the_staff_member]]
            }
        }
        if {$old_member ne {}} {accounts remove_group_member staff $old_member}
    }
    set values [dict create name $name position [string trim [dict getdef $body position {}]] member_id $member]
    if {$mode eq {add}} {
        dict set values public_id [public_id person]
        dict set values workspace_id $workspace
        persist db_execute [write_values [persist db_insert personnel] $values {member_id}]
        return [directory_redirect $workspace personnel added]
    }
    update_directory personnel $workspace $id $values {member_id}
    return [directory_redirect $workspace personnel updated]
}

# Save a person in the original shop only, with its existing staff group.
proc ::app::save_person {request params user} {
    save_scoped_person $request legacy
}

# Save the requesting owner's assignment roster without changing account grants.
proc ::app::save_team_person {request params user} {
    set scope [owner_scope $request $user]
    if {$scope eq {}} {return [owner_denied $request $user]}
    save_scoped_person $request [dict get $scope workspace_id]
}
