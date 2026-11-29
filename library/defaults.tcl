# The platform admin routes access this scope after their manifest permission check.
proc ::app::legacy_scope {} {return {workspace_id legacy name Workshop role administrator}}

proc ::app::team_member_changed {workspace person user active} {
    if {$active} {
        set name [string range [string trim [dict getdef $user display_name {}]] 0 79]
        if {$name eq {}} {set name {Team member}}
        set values [dict create public_id $person workspace_id $workspace name $name]
        set q [persist db_values [persist db_insert personnel] $values]
        persist db_execute [persist db_on_conflict $q {public_id} [dict create active 1]]
    } else {
        update_directory personnel $workspace $person [dict create active 0] {}
    }
}
