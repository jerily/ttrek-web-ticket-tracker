# Owners manage categories within the selected workspace.
proc ::app::team_categories {request params user} {
    category_management $request $user admin.jinja
}

proc ::app::category_management {request user template} {
    set scope [owner_scope $request $user]
    if {$scope eq {}} {return [owner_denied $request $user]}
    set workspace [dict get $scope workspace_id]
    set filters [dict getdef $request input query {}]
    set editing [dict getdef $filters edit {}]
    set row [find_row categories $workspace $editing]
    if {$editing ne {} && ($row eq {} || ![dict get $row active])} {
        return [respond 404 [package_text ttrek-web-ticket-tracker this_entry_is_no_longer_in_the_active_directory]]
    }
    set page [dict getdef $filters page 1]
    set offset [expr {($page - 1) * 20}]
    set bindings [dict create workspace $workspace]
    set q [persist db_where [scoped [persist db_select categories -expr {COUNT(*) AS total}] categories] -expr {active = 1}]
    set total [dict get [lindex [dict get [persist db_execute $q -params $bindings] rows] 0] total]
    set q [persist db_where [scoped [persist db_select categories] categories] -expr {active = 1}]
    set q [persist db_offset [persist db_limit [persist db_order_by $q -expr {name ASC, id ASC}] 20] $offset]
    set nodes {}
    foreach record [dict get [persist db_execute $q -params $bindings] rows] {
        lappend nodes [list M [string_fields $record {public_id name description}]]
    }
    set notice {}
    switch -- [dict getdef $filters saved {}] {
        added {set notice [package_text ttrek-web-ticket-tracker entry_added]}
        updated {set notice [package_text ttrek-web-ticket-tracker changes_saved]}
        removed {set notice [package_text ttrek-web-ticket-tracker entry_removed_from_the_active_directory]}
    }
    set fields [page_fields $user $scope admin [package_text ttrek-web-ticket-tracker categories]]
    dict set fields destination [list S [package_url ttrek-web-ticket-tracker /team/categories]]
    dict set fields console_view [list BOOL [expr {$template ne "admin.jinja"}]]
    dict set fields active_count [list N $total]
    dict set fields entries [list L $nodes]
    dict set fields editing [list BOOL [expr {$row ne {}}]]
    dict set fields item [list M [string_fields $row {public_id name description}]]
    dict set fields csrf [list S [csrf issue]]
    dict set fields notice [list S $notice]
    dict set fields page_number [list N $page]
    dict set fields prev [list S [expr {$page > 1 ? $page - 1 : 0}]]
    dict set fields next [list S [expr {$offset + 20 < $total && $page < 10000 ? $page + 1 : 0}]]
    return [package_render ttrek-web-ticket-tracker $template $fields]
}

# Update only a directory row in the authorized workspace.
proc ::app::update_category {workspace id values} {
    set q [persist db_where [scoped [write_values [persist db_update categories] $values {}] categories] -expr {public_id = :id}]
    return [persist db_execute $q -params [dict create workspace $workspace id $id]]
}

# Keep directory returns on the active workspace after a mutation.
proc ::app::category_redirect {workspace mode} {
    set root [package_url ttrek-web-ticket-tracker /team]
    return [redirect [workspace_url $workspace "$root/categories" [dict create saved $mode] {saved}]]
}

# Within the selected workspace, archive categories without changing historical tickets.
proc ::app::save_team_category {request params user} {
    set scope [owner_scope $request $user]
    if {$scope eq {}} {return [owner_denied $request $user]}
    set workspace [dict get $scope workspace_id]
    set body [dict get $request input body]
    if {![csrf verify [dict get $body csrf]]} {return [respond 403 [package_text ttrek-web-ticket-tracker reload_the_form_and_try_again]]}
    set mode [dict get $body mode]
    set id [dict getdef $body item_id {}]
    if {$mode ne {add}} {
        set existing [find_row categories $workspace $id]
        if {$existing eq {} || ![dict get $existing active]} {return [respond 404 [package_text ttrek-web-ticket-tracker category_not_found]]}
    }
    if {$mode eq {remove}} {
        update_category $workspace $id [dict create active 0]
        return [category_redirect $workspace removed]
    }
    set name [string trim [dict getdef $body name {}]]
    if {$name eq {}} {return [respond 422 [package_text ttrek-web-ticket-tracker enter_a_category_name]]}
    set key [string tolower $name]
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
            update_category $workspace [dict get $duplicate public_id] $values
        }
        return [category_redirect $workspace added]
    }
    if {$duplicate ne {} && [dict get $duplicate public_id] ne $id} {
        return [respond 409 [package_text ttrek-web-ticket-tracker that_name_belongs_to_another_category_choose_a_different]]
    }
    update_category $workspace $id $values
    return [category_redirect $workspace updated]
}

# Both widgets use the same workspace policy and management forms as the workspace pages.
proc ::app::tracker_settings {request user handler template} {
    set input [dict getdef $request input query {}]
    if {[dict getdef $input team {}] ne {}} {
        return [$handler $request $user $template]
    }
    set page [dict getdef $input workspace_page 1]
    set q [persist db_select team_memberships -columns workspace_id]
    set q [persist db_where $q -expr {member_id = :member AND active = 1 AND role = 'owner'}]
    set q [persist db_offset [persist db_limit [persist db_order_by $q -expr {id ASC}] 21] [expr {($page - 1) * 20}]]
    set candidates [dict get [persist db_execute $q -params [dict create member [dict get $user id]]] rows]
    set rows {}
    foreach row [lrange $candidates 0 19] {
        set id [dict get $row workspace_id]
        dict set request input query team $id
        set scope [owner_scope $request $user]
        if {[dict getdef $scope workspace_id {}] eq $id} {
            lappend rows [list M [dict create id [list S $id] name [list S [dict get $scope name]]]]
        }
    }
    set fields [dict create workspaces [list L $rows] previous [list N [expr {$page - 1}]] \
        next [list N [expr {[llength $candidates] > 20 && $page < 10000 ? $page + 1 : 0}]]]
    return [package_render ttrek-web-ticket-tracker tracker-workspace-picker.jinja $fields]
}

proc ::app::category_widget {request params user} {
    tracker_settings $request $user ::app::category_management tracker-category-widget.jinja
}
proc ::app::team_members_widget {request params user} {
    tracker_settings $request $user ::app::team_management tracker-team-widget.jinja
}
