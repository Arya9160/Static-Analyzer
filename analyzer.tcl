#!/usr/bin/env tclsh
# ==============================================================================
# Tcl Source Code Static Analyzer (Core Engine)
# Compatible with Tcl 8.6+
#
# Can be used:
#   1) As a library: source analyzer.tcl; ::TclAnalyzer::analyze_file $path
#   2) From CLI:     tclsh analyzer.tcl <file.tcl> [--format text|json]
# ==============================================================================

namespace eval ::TclAnalyzer {
    variable version "1.0.0"
}

# ------------------------------------------------------------------------------
# Helper: Create an issue dictionary
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::make_issue {severity line rule message {proc_name ""}} {
    return [dict create \
        severity  $severity \
        line      $line \
        rule      $rule \
        message   $message \
        proc_name $proc_name]
}

# ------------------------------------------------------------------------------
# Helper: Strip inline or full-line comments safely? We scan line-by-line and
# character-by-character for structural checks first.
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::check_structure {lines} {
    set issues {}
    set brace_stack {}
    set bracket_stack {}
    set in_quote 0
    set quote_start_line 0
    set line_num 0

    foreach line $lines {
        incr line_num
        set len [string length $line]
        set escaped 0
        set at_cmd_start 1

        for {set i 0} {$i < $len} {incr i} {
            set ch [string index $line $i]

            if {$escaped} {
                set escaped 0
                continue
            }

            if {$ch eq "\\"} {
                set escaped 1
                continue
            }

            # If at command start (and not inside braces/quotes), '#' starts a comment
            if {$at_cmd_start && !$in_quote && [llength $brace_stack] == 0} {
                if {[string is space $ch]} {
                    continue
                }
                if {$ch eq "#"} {
                    # Rest of line is comment (unless trailing backslash, handled simply)
                    break
                }
                set at_cmd_start 0
            }

            if {$ch eq "\"" && [llength $brace_stack] == 0} {
                if {$in_quote} {
                    set in_quote 0
                } else {
                    # Quote only starts quoting in Tcl if preceded by whitespace/start/bracket/brace
                    if {$i == 0 || [string is space [string index $line [expr {$i - 1}]]] || [string index $line [expr {$i - 1}]] in [list "\[" "\x7b" ";"]} {
                        set in_quote 1
                        set quote_start_line $line_num
                    }
                }
                continue
            }

            if {!$in_quote} {
                if {$ch eq "\{"} {
                    lappend brace_stack $line_num
                } elseif {$ch eq "\}"} {
                    if {[llength $brace_stack] == 0} {
                        lappend issues [make_issue "ERROR" $line_num "SYNTAX-BRACE" \
                            "Unexpected closing brace '\}' with no matching '\{'."]
                    } else {
                        set brace_stack [lrange $brace_stack 0 end-1]
                    }
                } elseif {$ch eq "\[" && [llength $brace_stack] == 0} {
                    lappend bracket_stack $line_num
                } elseif {$ch eq "\]" && [llength $brace_stack] == 0} {
                    if {[llength $bracket_stack] == 0} {
                        lappend issues [make_issue "ERROR" $line_num "SYNTAX-BRACKET" \
                            "Unexpected closing bracket '\]' with no matching '\['."]
                    } else {
                        set bracket_stack [lrange $bracket_stack 0 end-1]
                    }
                } elseif {$ch eq ";" && [llength $brace_stack] == 0} {
                    set at_cmd_start 1
                }
            }
        }

        # Check line continuation backslash at very end of line
        set line_continues 0
        if {$len > 0 && [string index $line end] eq "\\"} {
            # Count trailing backslashes
            set bs 0
            for {set j [expr {$len - 1}]} {$j >= 0 && [string index $line $j] eq "\\"} {incr j -1} {
                incr bs
            }
            if {$bs % 2 == 1} {
                set line_continues 1
            }
        }
        if {!$line_continues && [llength $brace_stack] == 0 && !$in_quote} {
            # New command starts on next line
        }
    }

    if {$in_quote} {
        lappend issues [make_issue "ERROR" $quote_start_line "SYNTAX-QUOTE" \
            "Unclosed double quote '\"' starting on line $quote_start_line."]
    }
    foreach open_line $brace_stack {
        lappend issues [make_issue "ERROR" $open_line "SYNTAX-BRACE" \
            "Unclosed opening brace '\{' on line $open_line."]
    }
    foreach open_line $bracket_stack {
        lappend issues [make_issue "ERROR" $open_line "SYNTAX-BRACKET" \
            "Unclosed opening bracket '\[' on line $open_line."]
    }

    return $issues
}

# ------------------------------------------------------------------------------
# Helper: Parse commands from source text while tracking line numbers.
# Returns a list of command records: {line words_list raw_text}
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::split_commands {source_text} {
    set commands {}
    set len [string length $source_text]
    set i 0
    set line 1

    while {$i < $len} {
        # Skip leading whitespace and newlines
        while {$i < $len} {
            set ch [string index $source_text $i]
            if {$ch eq "\n"} {
                incr line
                incr i
            } elseif {[string is space $ch] || $ch eq ";"} {
                incr i
            } else {
                break
            }
        }
        if {$i >= $len} break

        # Check for comment line
        if {[string index $source_text $i] eq "#"} {
            set comment_line $line
            set comment_start $i
            while {$i < $len} {
                set ch [string index $source_text $i]
                if {$ch eq "\n"} {
                    # Check if previous char was odd number of backslashes
                    set bs 0
                    set j [expr {$i - 1}]
                    while {$j >= $comment_start && [string index $source_text $j] eq "\\"} {
                        incr bs
                        incr j -1
                    }
                    incr line
                    incr i
                    if {$bs % 2 == 0} {
                        break
                    }
                } else {
                    incr i
                }
            }
            continue
        }

        # Parse one Tcl command (list of words until unescaped newline or ';')
        set cmd_start_line $line
        set words {}
        set cmd_done 0

        while {$i < $len && !$cmd_done} {
            # Skip horizontal whitespace between words
            while {$i < $len} {
                set ch [string index $source_text $i]
                if {$ch eq " " || $ch eq "\t" || $ch eq "\r"} {
                    incr i
                } elseif {$ch eq "\\"} {
                    if {$i + 1 < $len && [string index $source_text [expr {$i + 1}]] eq "\n"} {
                        incr i 2
                        incr line
                    } elseif {$i + 2 < $len && [string index $source_text [expr {$i + 1}]] eq "\r" && [string index $source_text [expr {$i + 2}]] eq "\n"} {
                        incr i 3
                        incr line
                    } else {
                        break
                    }
                } else {
                    break
                }
            }

            if {$i >= $len} break
            set ch [string index $source_text $i]
            if {$ch eq "\n"} {
                incr line
                incr i
                set cmd_done 1
                break
            }
            if {$ch eq ";"} {
                incr i
                set cmd_done 1
                break
            }

            # Read one word
            set word_start_line $line
            set ch [string index $source_text $i]

            if {$ch eq "\{"} {
                # Braced word
                set depth 1
                incr i
                set content_start $i
                while {$i < $len && $depth > 0} {
                    set c [string index $source_text $i]
                    if {$c eq "\\"} {
                        if {$i + 1 < $len} {
                            if {[string index $source_text [expr {$i + 1}]] eq "\n"} {
                                incr line
                            }
                            incr i 2
                            continue
                        }
                    } elseif {$c eq "\n"} {
                        incr line
                    } elseif {$c eq "\{"} {
                        incr depth
                    } elseif {$c eq "\}"} {
                        incr depth -1
                        if {$depth == 0} {
                            set content_end [expr {$i - 1}]
                            incr i
                            break
                        }
                    }
                    incr i
                }
                if {$depth > 0} {
                    set content_end [expr {$len - 1}]
                }
                set raw_word [string range $source_text $content_start $content_end]
                lappend words [dict create type "braced" text $raw_word line $word_start_line]
            } elseif {$ch eq "\""} {
                # Quoted word
                incr i
                set content_start $i
                set bracket_depth 0
                set closed 0
                while {$i < $len} {
                    set c [string index $source_text $i]
                    if {$c eq "\\"} {
                        if {$i + 1 < $len} {
                            if {[string index $source_text [expr {$i + 1}]] eq "\n"} {
                                incr line
                            }
                            incr i 2
                            continue
                        }
                    } elseif {$c eq "\n"} {
                        incr line
                    } elseif {$c eq "\["} {
                        incr bracket_depth
                    } elseif {$c eq "\]" && $bracket_depth > 0} {
                        incr bracket_depth -1
                    } elseif {$c eq "\"" && $bracket_depth == 0} {
                        set content_end [expr {$i - 1}]
                        incr i
                        set closed 1
                        break
                    }
                    incr i
                }
                if {!$closed} {
                    set content_end [expr {$len - 1}]
                }
                set raw_word [string range $source_text $content_start $content_end]
                lappend words [dict create type "quoted" text $raw_word line $word_start_line]
            } else {
                # Bare word
                set content_start $i
                set bracket_depth 0
                while {$i < $len} {
                    set c [string index $source_text $i]
                    if {$c eq "\\"} {
                        if {$i + 1 < $len} {
                            if {[string index $source_text [expr {$i + 1}]] eq "\n"} {
                                incr line
                            }
                            incr i 2
                            continue
                        }
                    } elseif {$c eq "\["} {
                        incr bracket_depth
                    } elseif {$c eq "\]" && $bracket_depth > 0} {
                        incr bracket_depth -1
                    } elseif {$bracket_depth == 0 && ($c eq " " || $c eq "\t" || $c eq "\r" || $c eq "\n" || $c eq ";")} {
                        break
                    }
                    incr i
                }
                set content_end [expr {$i - 1}]
                set raw_word [string range $source_text $content_start $content_end]
                lappend words [dict create type "bare" text $raw_word line $word_start_line]
            }
        }

        if {[llength $words] > 0} {
            lappend commands [dict create line $cmd_start_line words $words]
        }
    }

    return $commands
}

# ------------------------------------------------------------------------------
# Helper: Extract variable names referenced in a Tcl text snippet ($var, ${var}, $arr(k))
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::extract_var_reads {text} {
    set vars {}
    # Match ${name} (supports ::namespace::var without grabbing trailing single ':')
    foreach {_ name} [regexp -all -inline {\$\{((?:::)?[A-Za-z0-9_]+(?:::[A-Za-z0-9_]+)*)\}} $text] {
        lappend vars $name
    }
    # Match $name or $name(index)
    foreach {_ name} [regexp -all -inline {\$((?:::)?[A-Za-z0-9_]+(?:::[A-Za-z0-9_]+)*)(?:\([^)]*\))?} $text] {
        lappend vars $name
    }
    return [lsort -unique $vars]
}

# ------------------------------------------------------------------------------
# Helper: Normalize base variable name (strip array index like arr(key) -> arr)
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::base_var_name {name} {
    if {[regexp {^([A-Za-z0-9_:]+)\(.*\)$} $name -> base]} {
        return $base
    }
    return $name
}

# ------------------------------------------------------------------------------
# Helper: Compute line-by-line metrics and line-level lint checks
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::check_lines {lines} {
    set issues {}
    set total_lines [llength $lines]
    set blank_lines 0
    set comment_lines 0
    set code_lines 0
    set line_num 0

    foreach line $lines {
        incr line_num
        set trimmed [string trim $line]

        if {$trimmed eq ""} {
            incr blank_lines
            continue
        }

        if {[string index $trimmed 0] eq "#"} {
            incr comment_lines
            if {[regexp -nocase {\y(TODO|FIXME|HACK|XXX)\y} $trimmed -> tag]} {
                lappend issues [make_issue "INFO" $line_num "COMMENT-TODO" \
                    "Found $tag marker in comment: [string range $trimmed 0 70]"]
            }
        } else {
            incr code_lines
        }

        if {[string length $line] > 100} {
            lappend issues [make_issue "INFO" $line_num "LINE-LONG" \
                "Line exceeds 100 characters ([string length $line] chars)."]
        }

        if {[regexp {[ \t]+$} $line]} {
            lappend issues [make_issue "INFO" $line_num "TRAILING-WS" \
                "Line has trailing whitespace."]
        }
    }

    set metrics [dict create \
        total_lines   $total_lines \
        blank_lines   $blank_lines \
        comment_lines $comment_lines \
        code_lines    $code_lines]

    return [list $issues $metrics]
}

# ------------------------------------------------------------------------------
# Helper: Check an expression condition/body for common Tcl issues
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::check_expr_string {expr_text line rule_prefix proc_name} {
    set issues {}
    # Check numeric == or != against quoted string literal: e.g. $x == "abc" or "abc" != $x
    if {[regexp {(?:==|!=)\s*"[^"]*"|"[^"]*"\s*(?:==|!=)} $expr_text]} {
        lappend issues [make_issue "WARNING" $line "STR-CMP-NUMERIC" \
            "Numeric operator '==' or '!=' used with string literal; prefer 'eq' or 'ne' in Tcl." \
            $proc_name]
    }
    # Check accidental single '=' assignment syntax inside expr/if
    if {[regexp {(?:^|[^=<>!])=[^=]} $expr_text]} {
        lappend issues [make_issue "ERROR" $line "EXPR-SINGLE-EQ" \
            "Single '=' used inside expression; did you mean '==' or 'eq'?" \
            $proc_name]
    }
    return $issues
}

# ------------------------------------------------------------------------------
# Helper: Recursively analyze a block of commands
#   in_proc: 1 if inside a proc, 0 if top-level
#   proc_name: current proc name
#   state_var: name of caller's state dict (assigned vars, read vars, max_depth, branches)
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::analyze_block {source_text base_line depth in_proc proc_name state_var} {
    upvar 1 $state_var state
    set issues {}

    if {$depth > [dict get $state max_nesting]} {
        dict set state max_nesting $depth
    }

    set commands [split_commands $source_text]
    set terminated 0
    set term_cmd ""
    set term_line 0

    foreach cmd $commands {
        set words [dict get $cmd words]
        set raw_line [dict get $cmd line]
        set abs_line [expr {$base_line + $raw_line - 1}]

        set first_word [lindex $words 0]
        set cmd_name [dict get $first_word text]
        set cmd_type [dict get $first_word type]

        # Check unreachable code after return/break/continue/error in same block
        if {$terminated} {
            lappend issues [make_issue "WARNING" $abs_line "CODE-UNREACHABLE" \
                "Unreachable code '$cmd_name' after '$term_cmd' on line $term_line." \
                $proc_name]
            set terminated 0
        }

        # Collect variable reads across all words of command (except definitions)
        # Note: we handle set/proc/global/upvar specifically too
        set nwords [llength $words]

        switch -- $cmd_name {
            "proc" {
                if {$nwords != 4} {
                    lappend issues [make_issue "ERROR" $abs_line "PROC-SYNTAX" \
                        "'proc' requires exactly 3 arguments (name, args, body), got [expr {$nwords - 1}]." \
                        $proc_name]
                } else {
                    set pname [dict get [lindex $words 1] text]
                    set pargs_word [lindex $words 2]
                    set pbody_word [lindex $words 3]
                    set pbody_line [expr {$base_line + [dict get $pbody_word line] - 1}]
                    set pbody_text [dict get $pbody_word text]

                    # Record proc in global list
                    if {[dict exists $state seen_procs $pname]} {
                        set prev_line [dict get $state seen_procs $pname]
                        lappend issues [make_issue "WARNING" $abs_line "PROC-DUPLICATE" \
                            "Duplicate definition of procedure '$pname' (previously defined on line $prev_line)." \
                            $pname]
                    } else {
                        dict set state seen_procs $pname $abs_line
                    }

                    # Analyze proc body in its own isolated scope
                    set proc_result [analyze_proc $pname [dict get $pargs_word text] $pbody_text $abs_line $pbody_line]
                    set issues [concat $issues [lindex $proc_result 0]]
                    set proc_metric [lindex $proc_result 1]
                    set all_procs [dict get $state procs]
                    lappend all_procs $proc_metric
                    dict set state procs $all_procs
                }
            }

            "expr" {
                if {$nwords >= 2} {
                    set arg1 [lindex $words 1]
                    if {$nwords > 2 || [dict get $arg1 type] ne "braced"} {
                        lappend issues [make_issue "WARNING" $abs_line "EXPR-UNBRACED" \
                            "Unbraced 'expr' arguments; wrap expression in {...} to prevent double substitution and improve performance." \
                            $proc_name]
                    } else {
                        set issues [concat $issues [check_expr_string [dict get $arg1 text] $abs_line "EXPR" $proc_name]]
                    }
                }
                foreach w [lrange $words 1 end] {
                    foreach vr [extract_var_reads [dict get $w text]] {
                        dict set state read_vars $vr $abs_line
                    }
                }
            }

            "if" {
                dict incr state branches
                set idx 1
                while {$idx < $nwords} {
                    set cond_word [lindex $words $idx]
                    set cond_line [expr {$base_line + [dict get $cond_word line] - 1}]
                    if {[dict get $cond_word type] ne "braced"} {
                        lappend issues [make_issue "WARNING" $cond_line "COND-UNBRACED" \
                            "Unbraced 'if' condition; wrap condition in {...} to avoid double substitution." \
                            $proc_name]
                        # Consume unbraced condition tokens up to 'then' or the braced body block
                        while {$idx < $nwords} {
                            set cw [lindex $words $idx]
                            if {[dict get $cw text] eq "then" || [dict get $cw type] eq "braced"} {
                                break
                            }
                            foreach vr [extract_var_reads [dict get $cw text]] {
                                dict set state read_vars $vr $cond_line
                            }
                            incr idx
                        }
                    } else {
                        set issues [concat $issues [check_expr_string [dict get $cond_word text] $cond_line "IF" $proc_name]]
                        foreach vr [extract_var_reads [dict get $cond_word text]] {
                            dict set state read_vars $vr $cond_line
                        }
                        set issues [concat $issues [scan_embedded_cmds [dict get $cond_word text] $cond_line $depth $in_proc $proc_name state]]
                        incr idx
                    }
                    if {$idx < $nwords && [dict get [lindex $words $idx] text] eq "then"} {
                        incr idx
                    }
                    if {$idx < $nwords} {
                        set body_word [lindex $words $idx]
                        set body_line [expr {$base_line + [dict get $body_word line] - 1}]
                        set issues [concat $issues [analyze_block [dict get $body_word text] $body_line [expr {$depth + 1}] $in_proc $proc_name state]]
                        incr idx
                    }
                    if {$idx < $nwords} {
                        set kw [dict get [lindex $words $idx] text]
                        if {$kw eq "elseif"} {
                            dict incr state branches
                            incr idx
                            continue
                        } elseif {$kw eq "else"} {
                            incr idx
                            if {$idx < $nwords} {
                                set else_word [lindex $words $idx]
                                set else_line [expr {$base_line + [dict get $else_word line] - 1}]
                                set issues [concat $issues [analyze_block [dict get $else_word text] $else_line [expr {$depth + 1}] $in_proc $proc_name state]]
                                incr idx
                            }
                            break
                        } else {
                            # Implicit else body in Tcl if
                            set else_word [lindex $words $idx]
                            set else_line [expr {$base_line + [dict get $else_word line] - 1}]
                            set issues [concat $issues [analyze_block [dict get $else_word text] $else_line [expr {$depth + 1}] $in_proc $proc_name state]]
                            incr idx
                            break
                        }
                    }
                }
            }

            "while" {
                dict incr state branches
                if {$nwords >= 3} {
                    set cond_word [lindex $words 1]
                    set cond_line [expr {$base_line + [dict get $cond_word line] - 1}]
                    if {[dict get $cond_word type] ne "braced"} {
                        lappend issues [make_issue "WARNING" $cond_line "COND-UNBRACED" \
                            "Unbraced 'while' condition; wrap condition in {...} to prevent infinite loop / double evaluation." \
                            $proc_name]
                    } else {
                        set issues [concat $issues [check_expr_string [dict get $cond_word text] $cond_line "WHILE" $proc_name]]
                    }
                    foreach vr [extract_var_reads [dict get $cond_word text]] {
                        dict set state read_vars $vr $cond_line
                    }
                    set body_word [lindex $words 2]
                    set body_line [expr {$base_line + [dict get $body_word line] - 1}]
                    set issues [concat $issues [analyze_block [dict get $body_word text] $body_line [expr {$depth + 1}] $in_proc $proc_name state]]
                }
            }

            "for" {
                dict incr state branches
                if {$nwords >= 5} {
                    set start_w [lindex $words 1]
                    set test_w  [lindex $words 2]
                    set next_w  [lindex $words 3]
                    set body_w  [lindex $words 4]

                    set issues [concat $issues [analyze_block [dict get $start_w text] [expr {$base_line + [dict get $start_w line] - 1}] $depth $in_proc $proc_name state]]
                    if {[dict get $test_w type] ne "braced"} {
                        lappend issues [make_issue "WARNING" $abs_line "COND-UNBRACED" \
                            "Unbraced 'for' test condition; wrap in {...}." $proc_name]
                    }
                    foreach vr [extract_var_reads [dict get $test_w text]] {
                        dict set state read_vars $vr $abs_line
                    }
                    set issues [concat $issues [analyze_block [dict get $next_w text] [expr {$base_line + [dict get $next_w line] - 1}] $depth $in_proc $proc_name state]]
                    set issues [concat $issues [analyze_block [dict get $body_w text] [expr {$base_line + [dict get $body_w line] - 1}] [expr {$depth + 1}] $in_proc $proc_name state]]
                }
            }

            "foreach" {
                dict incr state branches
                if {$nwords >= 4} {
                    # foreach varlist list ?varlist2 list2 ...? body
                    set body_w [lindex $words end]
                    for {set k 1} {$k < $nwords - 1} {incr k 2} {
                        set vlist_text [dict get [lindex $words $k] text]
                        catch {
                            foreach vname $vlist_text {
                                dict set state assigned_vars $vname $abs_line
                            }
                        }
                        if {$k + 1 < $nwords - 1} {
                            foreach vr [extract_var_reads [dict get [lindex $words [expr {$k + 1}]] text]] {
                                dict set state read_vars $vr $abs_line
                            }
                        }
                    }
                    set body_line [expr {$base_line + [dict get $body_w line] - 1}]
                    set issues [concat $issues [analyze_block [dict get $body_w text] $body_line [expr {$depth + 1}] $in_proc $proc_name state]]
                }
            }

            "catch" {
                dict incr state branches
                if {$nwords >= 2} {
                    set body_w [lindex $words 1]
                    set body_line [expr {$base_line + [dict get $body_w line] - 1}]
                    set issues [concat $issues [analyze_block [dict get $body_w text] $body_line [expr {$depth + 1}] $in_proc $proc_name state]]
                    if {$nwords >= 3} {
                        set res_var [dict get [lindex $words 2] text]
                        dict set state assigned_vars [base_var_name $res_var] $abs_line
                    }
                    if {$nwords >= 4} {
                        set opt_var [dict get [lindex $words 3] text]
                        dict set state assigned_vars [base_var_name $opt_var] $abs_line
                    }
                }
            }

            "switch" {
                dict incr state branches
                foreach w [lrange $words 1 end-1] {
                    foreach vr [extract_var_reads [dict get $w text]] {
                        dict set state read_vars $vr $abs_line
                    }
                }
                if {$nwords >= 3} {
                    set last_w [lindex $words end]
                    if {[dict get $last_w type] eq "braced"} {
                        # Try parsing switch pattern-body pairs
                        set body_txt [dict get $last_w text]
                        set body_base [expr {$base_line + [dict get $last_w line] - 1}]
                        if {![catch {llength $body_txt} pair_len] && $pair_len % 2 == 0} {
                            foreach {pat arm_body} $body_txt {
                                if {$arm_body ne "-"} {
                                    dict incr state branches
                                    set issues [concat $issues [analyze_block $arm_body $body_base [expr {$depth + 1}] $in_proc $proc_name state]]
                                }
                            }
                        }
                    }
                }
            }

            "set" {
                if {$nwords == 2} {
                    # Reading variable via [set var]
                    set vname [base_var_name [dict get [lindex $words 1] text]]
                    if {![string match "*\$*" $vname]} {
                        dict set state read_vars $vname $abs_line
                    }
                    foreach vr [extract_var_reads [dict get [lindex $words 1] text]] {
                        dict set state read_vars $vr $abs_line
                    }
                } elseif {$nwords >= 3} {
                    set vname [base_var_name [dict get [lindex $words 1] text]]
                    set val_w [lindex $words 2]
                    # Check reads in RHS and embedded [...] first before marking assigned
                    foreach vr [extract_var_reads [dict get $val_w text]] {
                        dict set state read_vars $vr $abs_line
                    }
                    # Also check nested command substitutions inside RHS
                    set issues [concat $issues [scan_embedded_cmds [dict get $val_w text] $abs_line $depth $in_proc $proc_name state]]
                    if {![string match "*\$*" $vname]} {
                        dict set state assigned_vars $vname $abs_line
                    }
                }
            }

            "incr" - "append" - "lappend" {
                if {$nwords >= 2} {
                    set vname [base_var_name [dict get [lindex $words 1] text]]
                    if {$cmd_name eq "incr"} {
                        # incr expects variable to exist (except in Tcl 8.5+ where incr initializes to 0, still good to track)
                        dict set state read_vars $vname $abs_line
                    }
                    dict set state assigned_vars $vname $abs_line
                    foreach w [lrange $words 2 end] {
                        foreach vr [extract_var_reads [dict get $w text]] {
                            dict set state read_vars $vr $abs_line
                        }
                        set issues [concat $issues [scan_embedded_cmds [dict get $w text] $abs_line $depth $in_proc $proc_name state]]
                    }
                }
            }

            "lassign" {
                if {$nwords >= 3} {
                    foreach vr [extract_var_reads [dict get [lindex $words 1] text]] {
                        dict set state read_vars $vr $abs_line
                    }
                    foreach w [lrange $words 2 end] {
                        set vname [base_var_name [dict get $w text]]
                        dict set state assigned_vars $vname $abs_line
                    }
                }
            }

            "global" {
                if {$in_proc} {
                    lappend issues [make_issue "INFO" $abs_line "GLOBAL-USAGE" \
                        "Use of 'global' inside proc '$proc_name'; consider passing values as arguments or using namespaces." \
                        $proc_name]
                }
                foreach w [lrange $words 1 end] {
                    set vname [base_var_name [dict get $w text]]
                    dict set state assigned_vars $vname $abs_line
                    dict set state external_vars $vname 1
                }
            }

            "variable" {
                for {set k 1} {$k < $nwords} {incr k 2} {
                    set vname [base_var_name [dict get [lindex $words $k] text]]
                    dict set state assigned_vars $vname $abs_line
                    dict set state external_vars $vname 1
                    if {$k + 1 < $nwords} {
                        foreach vr [extract_var_reads [dict get [lindex $words [expr {$k + 1}]] text]] {
                            dict set state read_vars $vr $abs_line
                        }
                    }
                }
            }

            "upvar" {
                # upvar ?level? otherVar myVar ...
                set start_idx 1
                if {$nwords >= 2} {
                    set w1 [dict get [lindex $words 1] text]
                    if {[string match "#*" $w1] || [string is integer -strict $w1]} {
                        set start_idx 2
                    }
                }
                for {set k $start_idx} {$k + 1 < $nwords} {incr k 2} {
                    set my_var [base_var_name [dict get [lindex $words [expr {$k + 1}]] text]]
                    dict set state assigned_vars $my_var $abs_line
                    dict set state external_vars $my_var 1
                }
            }

            "regexp" - "regsub" - "scan" - "gets" {
                foreach w [lrange $words 1 end] {
                    set txt [dict get $w text]
                    foreach vr [extract_var_reads $txt] {
                        dict set state read_vars $vr $abs_line
                    }
                }
                # Mark trailing non-option bare words as potential output variables
                if {$cmd_name eq "gets" && $nwords >= 3} {
                    set vname [base_var_name [dict get [lindex $words 2] text]]
                    dict set state assigned_vars $vname $abs_line
                } elseif {$cmd_name eq "scan" && $nwords >= 4} {
                    foreach w [lrange $words 3 end] {
                        dict set state assigned_vars [base_var_name [dict get $w text]] $abs_line
                    }
                } elseif {$cmd_name in {"regexp" "regsub"}} {
                    # Anything after "--" or non-flag trailing args after pattern & input
                    set past_opts 0
                    set pos_args 0
                    foreach w [lrange $words 1 end] {
                        set txt [dict get $w text]
                        if {!$past_opts && $txt eq "--"} {
                            set past_opts 1
                            continue
                        }
                        if {!$past_opts && [string index $txt 0] eq "-"} {
                            continue
                        }
                        set past_opts 1
                        incr pos_args
                        set min_pos [expr {$cmd_name eq "regexp" ? 3 : 4}]
                        if {$pos_args >= $min_pos && [dict get $w type] eq "bare" && ![string match "\$*" $txt]} {
                            dict set state assigned_vars [base_var_name $txt] $abs_line
                        }
                    }
                }
            }

            "eval" {
                set has_var 0
                foreach w [lrange $words 1 end] {
                    set txt [dict get $w text]
                    if {[string match "*\$*" $txt] && [dict get $w type] ne "braced"} {
                        set has_var 1
                    }
                    foreach vr [extract_var_reads $txt] {
                        dict set state read_vars $vr $abs_line
                    }
                }
                if {$has_var} {
                    lappend issues [make_issue "WARNING" $abs_line "EVAL-UNSAFE" \
                        "Dynamic 'eval' with variable substitution; prefer '{*}' expansion or 'list' to avoid code injection." \
                        $proc_name]
                }
            }

            "exec" {
                set has_shell 0
                foreach w [lrange $words 1 end] {
                    set txt [dict get $w text]
                    if {[regexp {\$\w+} $txt] && [regexp {^(sh|bash|cmd|cmd\.exe)$} [dict get [lindex $words 1] text]]} {
                        set has_shell 1
                    }
                    foreach vr [extract_var_reads $txt] {
                        dict set state read_vars $vr $abs_line
                    }
                }
                if {$has_shell} {
                    lappend issues [make_issue "WARNING" $abs_line "EXEC-SHELL" \
                        "Passing interpolated variables to a shell via 'exec' risks command injection." \
                        $proc_name]
                }
            }

            "return" - "break" - "continue" - "error" {
                foreach w [lrange $words 1 end] {
                    if {[dict get $w type] ne "braced"} {
                        foreach vr [extract_var_reads [dict get $w text]] {
                            dict set state read_vars $vr $abs_line
                        }
                        set issues [concat $issues [scan_embedded_cmds [dict get $w text] $abs_line $depth $in_proc $proc_name state]]
                    }
                }
                set terminated 1
                set term_cmd $cmd_name
                set term_line $abs_line
            }

            default {
                foreach w $words {
                    set txt [dict get $w text]
                    if {[dict get $w type] ne "braced"} {
                        foreach vr [extract_var_reads $txt] {
                            dict set state read_vars $vr $abs_line
                        }
                        set issues [concat $issues [scan_embedded_cmds $txt $abs_line $depth $in_proc $proc_name state]]
                    }
                }
            }
        }
    }

    return $issues
}

# ------------------------------------------------------------------------------
# Helper: Scan embedded [command ...] substitutions inside unbraced words/quotes
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::scan_embedded_cmds {text base_line depth in_proc proc_name state_var} {
    upvar 1 $state_var state
    set issues {}
    set len [string length $text]
    set i 0

    while {$i < $len} {
        set c [string index $text $i]
        if {$c eq "\\"} {
            incr i 2
            continue
        }
        if {$c eq "\["} {
            set sub_start [expr {$i + 1}]
            set bdepth 1
            incr i
            while {$i < $len && $bdepth > 0} {
                set sc [string index $text $i]
                if {$sc eq "\\"} {
                    incr i 2
                    continue
                } elseif {$sc eq "\["} {
                    incr bdepth
                } elseif {$sc eq "\]"} {
                    incr bdepth -1
                    if {$bdepth == 0} {
                        set sub_txt [string range $text $sub_start [expr {$i - 1}]]
                        set issues [concat $issues [analyze_block $sub_txt $base_line $depth $in_proc $proc_name state]]
                        incr i
                        break
                    }
                }
                incr i
            }
        } else {
            incr i
        }
    }
    return $issues
}

# ------------------------------------------------------------------------------
# Helper: Analyze a single proc definition
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::analyze_proc {pname pargs_text pbody_text def_line body_line} {
    set issues {}
    set state [dict create \
        assigned_vars [dict create] \
        read_vars     [dict create] \
        external_vars [dict create] \
        seen_procs    [dict create] \
        procs         {} \
        max_nesting   0 \
        branches      0]

    # Parse argument list
    set arg_names {}
    if {![catch {llength $pargs_text}]} {
        foreach arg_item $pargs_text {
            set aname [lindex $arg_item 0]
            if {$aname ne ""} {
                lappend arg_names $aname
                dict set state assigned_vars $aname $def_line
            }
        }
    }

    # Analyze proc body
    set body_issues [analyze_block $pbody_text $body_line 1 1 $pname state]
    set issues [concat $issues $body_issues]

    set body_lines [llength [split $pbody_text "\n"]]
    set max_nesting [dict get $state max_nesting]
    set complexity [expr {1 + [dict get $state branches]}]

    if {$body_lines > 50} {
        lappend issues [make_issue "INFO" $def_line "PROC-LONG" \
            "Procedure '$pname' is $body_lines lines long (consider refactoring > 50 lines)." \
            $pname]
    }

    if {$max_nesting > 4} {
        lappend issues [make_issue "WARNING" $def_line "NESTING-DEEP" \
            "Procedure '$pname' reaches nesting depth $max_nesting (recommended <= 4)." \
            $pname]
    }

    # Check unused arguments
    set read_vars [dict get $state read_vars]
    set ext_vars  [dict get $state external_vars]
    foreach aname $arg_names {
        if {$aname eq "args" || [string index $aname 0] eq "_"} continue
        if {![dict exists $read_vars $aname] && ![dict exists $ext_vars $aname]} {
            lappend issues [make_issue "WARNING" $def_line "ARG-UNUSED" \
                "Argument '$aname' in proc '$pname' is never used." \
                $pname]
        }
    }

    # Check read variables that were never assigned/declared in this proc
    set assigned_vars [dict get $state assigned_vars]
    set builtins {env tcl_platform tcl_version tcl_patchLevel errorCode errorInfo auto_path argc argv argv0}
    dict for {vname rline} $read_vars {
        set bname [base_var_name $vname]
        # Skip qualified namespace variables (::foo::bar) and Tcl built-ins
        if {[string match "*::*" $bname] || $bname in $builtins} continue
        if {![dict exists $assigned_vars $bname] && ![dict exists $ext_vars $bname]} {
            lappend issues [make_issue "WARNING" $rline "VAR-UNINIT" \
                "Variable '\$$bname' in proc '$pname' may be used before assignment (or missing 'global'/'variable')." \
                $pname]
        }
    }

    # Check assigned local variables that are never read (skip args, external, & qualified namespace vars)
    dict for {vname aline} $assigned_vars {
        if {$vname in $arg_names || [dict exists $ext_vars $vname] || [string index $vname 0] eq "_" || [string match "*::*" $vname]} continue
        if {![dict exists $read_vars $vname]} {
            lappend issues [make_issue "INFO" $aline "VAR-UNUSED" \
                "Local variable '$vname' in proc '$pname' is assigned but never read." \
                $pname]
        }
    }

    set proc_metric [dict create \
        name       $pname \
        line       $def_line \
        lines      $body_lines \
        args_count [llength $arg_names] \
        args       $arg_names \
        complexity $complexity \
        nesting    $max_nesting]

    return [list $issues $proc_metric]
}

# ------------------------------------------------------------------------------
# Public API: Analyze Tcl source string
# Returns dict with keys: issues, procs, metrics, counts
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::analyze_source {source_text} {
    set start_ms [clock milliseconds]
    # Normalize CRLF -> LF
    set norm_text [string map {"\r\n" "\n" "\r" "\n"} $source_text]
    set lines [split $norm_text "\n"]

    set issues {}

    # 1. Structural syntax checks
    set struct_issues [check_structure $lines]
    set issues [concat $issues $struct_issues]

    # 2. Line-level checks & line metrics
    lassign [check_lines $lines] line_issues line_metrics
    set issues [concat $issues $line_issues]

    # 3. Command / semantic AST-like analysis
    set top_state [dict create \
        assigned_vars [dict create] \
        read_vars     [dict create] \
        external_vars [dict create] \
        seen_procs    [dict create] \
        procs         {} \
        max_nesting   0 \
        branches      0]

    set sem_issues [analyze_block $norm_text 1 0 0 "<top-level>" top_state]
    set issues [concat $issues $sem_issues]

    # Sort issues by line number, then severity priority
    set sev_rank [dict create "ERROR" 1 "WARNING" 2 "INFO" 3]
    set sorted_issues [lsort -command [list ::TclAnalyzer::compare_issues $sev_rank] $issues]

    # Count severities
    set errors 0
    set warnings 0
    set infos 0
    foreach iss $sorted_issues {
        switch -- [dict get $iss severity] {
            "ERROR"   { incr errors }
            "WARNING" { incr warnings }
            "INFO"    { incr infos }
        }
    }

    set elapsed_ms [expr {[clock milliseconds] - $start_ms}]
    set procs [dict get $top_state procs]
    dict set line_metrics proc_count [llength $procs]
    dict set line_metrics elapsed_ms $elapsed_ms

    return [dict create \
        issues  $sorted_issues \
        procs   $procs \
        metrics $line_metrics \
        counts  [dict create error $errors warning $warnings info $infos total [llength $sorted_issues]]]
}

proc ::TclAnalyzer::compare_issues {sev_rank a b} {
    set la [dict get $a line]
    set lb [dict get $b line]
    if {$la != $lb} {
        return [expr {$la - $lb}]
    }
    set sa [dict get $sev_rank [dict get $a severity]]
    set sb [dict get $sev_rank [dict get $b severity]]
    return [expr {$sa - $sb}]
}

# ------------------------------------------------------------------------------
# Public API: Analyze a file on disk
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::analyze_file {filepath} {
    if {![file exists $filepath]} {
        error "File not found: $filepath"
    }
    set fh [open $filepath r]
    fconfigure $fh -encoding utf-8
    set content [read $fh]
    close $fh

    set result [analyze_source $content]
    dict set result file $filepath
    return $result
}

# ------------------------------------------------------------------------------
# Public API: Format analysis report as plain text
# ------------------------------------------------------------------------------
proc ::TclAnalyzer::format_report {result {label "Source"}} {
    set metrics [dict get $result metrics]
    set counts  [dict get $result counts]
    set issues  [dict get $result issues]
    set procs   [dict get $result procs]

    set out {}
    lappend out "========================================================================"
    lappend out " Tcl Static Analyzer Report: $label"
    lappend out "========================================================================"
    lappend out [format " Lines: %d total | %d code | %d comments | %d blank | Procs: %d" \
        [dict get $metrics total_lines] \
        [dict get $metrics code_lines] \
        [dict get $metrics comment_lines] \
        [dict get $metrics blank_lines] \
        [dict get $metrics proc_count]]
    lappend out [format " Issues: %d total (%d errors, %d warnings, %d info) | Time: %d ms" \
        [dict get $counts total] \
        [dict get $counts error] \
        [dict get $counts warning] \
        [dict get $counts info] \
        [dict get $metrics elapsed_ms]]
    lappend out "------------------------------------------------------------------------"

    if {[llength $issues] == 0} {
        lappend out " No issues found. Clean code!"
    } else {
        lappend out ""
        lappend out "FINDINGS:"
        foreach iss $issues {
            set sev  [dict get $iss severity]
            set line [dict get $iss line]
            set rule [dict get $iss rule]
            set msg  [dict get $iss message]
            lappend out [format "  \[%-7s\] Line %-4d %-16s %s" $sev $line $rule $msg]
        }
    }

    if {[llength $procs] > 0} {
        lappend out ""
        lappend out "PROCEDURES:"
        lappend out [format "  %-24s %-6s %-6s %-6s %-10s %-8s" "Name" "Line" "Lines" "Args" "Complexity" "Nesting"]
        lappend out "  ----------------------------------------------------------------------"
        foreach p $procs {
            lappend out [format "  %-24s %-6d %-6d %-6d %-10d %-8d" \
                [dict get $p name] \
                [dict get $p line] \
                [dict get $p lines] \
                [dict get $p args_count] \
                [dict get $p complexity] \
                [dict get $p nesting]]
        }
    }

    lappend out "========================================================================"
    return [join $out "\n"]
}

# ------------------------------------------------------------------------------
# CLI Entry Point (only runs if invoked directly with tclsh analyzer.tcl)
# ------------------------------------------------------------------------------
if {[info exists argv0] && [file normalize $argv0] eq [file normalize [info script]]} {
    if {[llength $argv] < 1} {
        puts stderr "Usage: tclsh [file tail [info script]] <file.tcl>"
        exit 1
    }
    set target [lindex $argv 0]
    if {[catch {set res [::TclAnalyzer::analyze_file $target]} err]} {
        puts stderr "Error: $err"
        exit 2
    }
    puts [::TclAnalyzer::format_report $res $target]
    if {[dict get $res counts error] > 0} {
        exit 1
    }
    exit 0
}
