# Unit tests for ::TclAnalyzer
set dir [file dirname [file normalize [info script]]]
source [file join $dir analyzer.tcl]

set failures 0

proc assert_has_rule {name source_code rule_id} {
    global failures
    set res [::TclAnalyzer::analyze_source $source_code]
    set found 0
    foreach iss [dict get $res issues] {
        if {[dict get $iss rule] eq $rule_id} {
            set found 1
            break
        }
    }
    if {!$found} {
        puts stderr "FAIL \[$name\]: Expected rule '$rule_id' not found."
        incr failures
    } else {
        puts "PASS \[$name\]: Detected $rule_id"
    }
}

proc assert_clean {name source_code} {
    global failures
    set res [::TclAnalyzer::analyze_source $source_code]
    set cnt [dict get $res counts total]
    if {$cnt != 0} {
        puts stderr "FAIL \[$name\]: Expected 0 issues, got $cnt:"
        foreach iss [dict get $res issues] {
            puts stderr "  $iss"
        }
        incr failures
    } else {
        puts "PASS \[$name\]: Clean code produced 0 issues"
    }
}

# 1. Clean code test
assert_clean "clean_proc" {
proc add_nums {a b} {
    set sum [expr {$a + $b}]
    return $sum
}
puts [add_nums 3 4]
}

# 2. Structural brace error
assert_has_rule "unclosed_brace" "proc foo {x} {\n    puts \$x\n" "SYNTAX-BRACE"

# 3. Unbraced expr
assert_has_rule "expr_unbraced" "set x 5\nset y \[expr \$x + 1\]\n" "EXPR-UNBRACED"

# 4. Unbraced if condition
assert_has_rule "cond_unbraced" "set x 1\nif \$x == 1 {\n    puts ok\n}\n" "COND-UNBRACED"

# 5. String comparison with ==
assert_has_rule "str_cmp_numeric" "proc f {s} {\n    if {\$s == \"hi\"} {\n        return 1\n    }\n    return 0\n}\n" "STR-CMP-NUMERIC"

# 6. Unused proc argument & unused local var
assert_has_rule "arg_unused" "proc g {a b} {\n    return \$a\n}\n" "ARG-UNUSED"
assert_has_rule "var_unused" "proc h {a} {\n    set tmp 42\n    return \$a\n}\n" "VAR-UNUSED"

# 7. Uninitialized variable in proc
assert_has_rule "var_uninit" "proc k {a} {\n    return \[expr {\$a + \$missing}\]\n}\n" "VAR-UNINIT"

# 8. Unreachable code after return
assert_has_rule "code_unreachable" "proc r {a} {\n    return \$a\n    puts dead\n}\n" "CODE-UNREACHABLE"

# 9. Duplicate proc
assert_has_rule "proc_duplicate" "proc p {} {}\nproc p {} {}\n" "PROC-DUPLICATE"

# 10. Unsafe eval
assert_has_rule "eval_unsafe" "set cmd \"puts hi\"\neval \$cmd\n" "EVAL-UNSAFE"

# 11. Single '=' in expr
assert_has_rule "expr_single_eq" "set x 1\nif {\$x = 2} {\n    puts bad\n}\n" "EXPR-SINGLE-EQ"

if {$failures > 0} {
    puts stderr "\n$failures test(s) FAILED."
    exit 1
}
puts "\nAll tests PASSED!"
exit 0
