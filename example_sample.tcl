# ==============================================================================
# example_sample.tcl - Sample Tcl script for testing Tcl Static Analyzer
# Contains intentional bugs & anti-patterns to demonstrate static analysis.
# ==============================================================================

package require Tcl 8.6

set app_version "1.0"

# TODO: Refactor discount calculation and remove unused test variables
proc calculate_discount {price rate unused_flag} {
    global app_version
    set discount 0
    set temp_debug "never used"

    # 1) Unbraced expr (security & bytecode performance issue)
    set discount [expr $price * $rate / 100.0]

    # 2) Unbraced 'if' condition & numeric '==' used with string literal
    if $price > 100 {
        set tier "VIP"
        if {$tier == "VIP"} {
            set final [expr {$price - $discount}]
            return $final
        }
    }

    # 3) Variable 'fallback_bonus' read without being initialized in proc
    set total [expr {$price - $discount + $fallback_bonus}]
    return $total

    # 4) Unreachable code after return
    puts "This line will never execute"
}

# 5) Duplicate procedure definition & single '=' mistake inside condition
proc calculate_discount {a b} {
    if {$a = 10} {
        return $b
    }
    return $a
}

# 6) Unsafe dynamic eval
set user_cmd "puts hello"
eval $user_cmd
