# Show assignments only within the workspace the signed-in member has opened.
proc ::app::account {request params user} {
    set scope [workspace_scope $request $user]
    if {$scope eq {}} {return [workspace_denied $request $user]}
    set member [dict get $user id]
    set workspace [dict get $scope workspace_id]
    set bindings [dict create workspace $workspace]
    set number [dict getdef $request input query page 1]
    set offset [expr {($number - 1) * 20}]
    set person {}
    if {$workspace eq {legacy}} {
        set q [persist db_where [scoped [persist db_select personnel] personnel] -expr {active = 1 AND member_id = :member}]
        set person [lindex [dict get [persist db_execute $q -params [dict merge $bindings [dict create member $member]]] rows] 0]
    } else {
        set person [find_row personnel $workspace [dict get $scope person_id]]
    }
    set total 0
    set rows {}
    if {$person ne {} && [dict get $person active]} {
        dict set bindings person [dict get $person public_id]
        set q [persist db_where [scoped [persist db_select tickets -expr {COUNT(*) AS total}] tickets] -expr {assignee_id = :person}]
        set total [dict get [lindex [dict get [persist db_execute $q -params $bindings] rows] 0] total]
        set q [persist db_where [scoped [ticket_query] tickets] -expr {tickets.assignee_id = :person}]
        set q [persist db_order_by $q -expr {(tickets.status = 'resolved') ASC, tickets.priority DESC, tickets.updated_at DESC, tickets.id DESC}]
        set q [persist db_offset [persist db_limit $q 20] $offset]
        foreach row [dict get [persist db_execute $q -params $bindings] rows] {
            lappend rows [ticket_node $row]
        }
    }
    set fields [page_fields $user $scope account [package_text ttrek-web-ticket-tracker account]]
    dict set fields member_id [list S $member]
    dict set fields person_name [list S [dict getdef $person name {}]]
    dict set fields tickets [list L $rows]
    dict set fields total [list N $total]
    dict set fields page_number [list N $number]
    dict set fields prev [list S [expr {$number > 1 ? [workspace_url $workspace [package_url ttrek-web-ticket-tracker /account] [dict create page [expr {$number - 1}]] {page}] : {}}]]
    dict set fields next [list S [expr {$offset + 20 < $total && $number < 10000 ? [workspace_url $workspace [package_url ttrek-web-ticket-tracker /account] [dict create page [expr {$number + 1}]] {page}] : {}}]]
    return [package_render ttrek-web-ticket-tracker account.jinja $fields]
}
