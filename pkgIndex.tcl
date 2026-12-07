package ifneeded ttrek-web-ticket-tracker 0.1.10 [list source [file join $dir tracker.tcl]]
package ifneeded ttrek-web-ticket-tracker::manifest 0.1.10 [list apply {{dir} {
    package require ttrek-web-core 0.2.16
    ::ttrek::web::core::register ttrek-web-ticket-tracker $dir
    package provide ttrek-web-ticket-tracker::manifest 0.1.10
}} $dir]

package ifneeded ttrek-web-ticket-tracker::handler 1.0 [list source [file join $dir handler.tcl]]
