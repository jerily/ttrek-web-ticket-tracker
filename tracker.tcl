namespace eval ::ttrek::web::tracker {
    variable root [file dirname [file normalize [info script]]]
}
package require ttrek-web-ticket-tracker::manifest 0.3.3
package require ttrek-web-team 0.3.2

# Supply safe routes and their installation directory to the application's dispatcher.
proc ::ttrek::web::tracker::mount {args} {
    set options [::ttrek::web::core::options {-prefix /} {*}$args]
    return [::ttrek::web::team::handler_mount ttrek-web-ticket-tracker [dict get $options -prefix]]
}

# Render a trusted GET handler through the host's normal request policy and transaction.
proc ::ttrek::web::tracker::widget {dispatch action properties request context} {
    dict set request method GET
    set response [{*}$dispatch $action $request $context]
    set status [dict get $response statusCode]
    if {$status != 200} {
        throw [list WEB CORE $status] [dict get $response body]
    }
    return [dict create content [list S [dict get $response body]]]
}

package provide ttrek-web-ticket-tracker 0.3.3
