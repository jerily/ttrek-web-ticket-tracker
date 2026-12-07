namespace eval ::ttrek::web::tracker {
    variable root [file dirname [file normalize [info script]]]
}
package require ttrek-web-ticket-tracker::manifest 0.1.10
package require ttrek-web-team 0.1.6

# Supply safe routes and their installation directory to the application's dispatcher.
proc ::ttrek::web::tracker::mount {args} {
    set options [::ttrek::web::core::options {-prefix /} {*}$args]
    return [::ttrek::web::team::handler_mount ttrek-web-ticket-tracker [dict get $options -prefix]]
}

package provide ttrek-web-ticket-tracker 0.1.10
