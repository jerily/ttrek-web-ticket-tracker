# Resolve named workspaces for the shared membership policy.
proc ::app::team_workspace {workspace now} {
    set q [persist db_where [persist db_select tracker_workspaces -columns name] -expr {public_id = :workspace}]
    set row [lindex [dict get [persist db_execute $q -params [dict create workspace $workspace]] rows] 0]
    return [dict create name [dict getdef $row name {}] available [expr {$row ne {}}]]
}
