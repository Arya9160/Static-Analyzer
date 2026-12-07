#!/usr/bin/env wish
# ==============================================================================
# Tcl Source Code Static Analyzer - Tk GUI
# Run with: wish gui.tcl [optional_file.tcl]
# ==============================================================================

package require Tk 8.6

set script_dir [file dirname [file normalize [info script]]]
source [file join $script_dir analyzer.tcl]

namespace eval ::TclAnalyzerGUI {
    variable current_file ""
    variable last_result  {}
    variable filter_mode  "ALL"
    variable status_text  "Ready. Open a .tcl file or click 'Load Example', then click 'Analyze'."
    variable cursor_pos   "Ln 1, Col 1"

    # Widget references
    variable w_code
    variable w_linenum
    variable w_issues_tree
    variable w_procs_tree
    variable w_report_text
    variable w_notebook
    variable w_lbl_lines
    variable w_lbl_code
    variable w_lbl_procs
    variable w_lbl_err
    variable w_lbl_warn
    variable w_lbl_info
}

# ------------------------------------------------------------------------------
# Fallback sample Tcl script if example_sample.tcl is not beside gui.tcl
# ------------------------------------------------------------------------------
proc ::TclAnalyzerGUI::sample_code {} {
    return {# Sample Tcl script with intentional static analysis findings
package require Tcl 8.6

set app_version "1.0"

# TODO: Refactor calculation logic and remove debug variables
proc calculate_discount {price rate unused_flag} {
    global app_version
    set discount 0
    set temp_unused "never read"

    # Unbraced expr (security + performance warning)
    set discount [expr $price * $rate / 100.0]

    # Unbraced if condition and == used on string literal
    if $price > 100 {
        set label "VIP"
        if {$label == "VIP"} {
            set final [expr {$price - $discount}]
            return $final
        }
    }

    # Reading potentially uninitialized variable 'fallback_bonus'
    set total [expr {$price - $discount + $fallback_bonus}]
    return $total

    # Unreachable code after return
    puts "This will never execute"
}

proc calculate_discount {a b} {
    # Duplicate proc definition & single '=' mistake inside expr
    if {$a = 10} {
        return $b
    }
    return $a
}

# Unsafe eval with variable interpolation
set user_cmd "puts hello"
eval $user_cmd
}
}

# ------------------------------------------------------------------------------
# Build UI
# ------------------------------------------------------------------------------
proc ::TclAnalyzerGUI::build_ui {} {
    variable w_code
    variable w_linenum
    variable w_issues_tree
    variable w_procs_tree
    variable w_report_text
    variable w_notebook
    variable w_lbl_lines
    variable w_lbl_code
    variable w_lbl_procs
    variable w_lbl_err
    variable w_lbl_warn
    variable w_lbl_info

    # Clean up previous UI widgets if re-sourced in an interactive wish session
    foreach w {.toolbar .metrics .mainpane .statusbar} {
        if {[winfo exists $w]} {
            destroy $w
        }
    }

    wm title . "Tcl Source Code Static Analyzer"
    wm geometry . "1120x760+80+50"
    wm minsize . 820 560

    # Use clean ttk theme
    catch {
        if {"clam" in [ttk::style theme names]} {
            ttk::style theme use clam
        }
    }

    # Custom styles
    ttk::style configure Toolbar.TFrame -background "#f3f4f6"
    ttk::style configure Metric.TLabel -padding {8 3} -font {SegoeUI 9 bold}
    ttk::style configure Treeview -rowheight 23 -font {SegoeUI 9}
    ttk::style configure Treeview.Heading -font {SegoeUI 9 bold}

    set mono_font [expr {$::tcl_platform(platform) eq "windows" ? {Consolas 10} : {Courier 10}}]

    # --- Top Toolbar ---
    set tb [ttk::frame .toolbar -padding {8 6} -style Toolbar.TFrame]
    pack $tb -side top -fill x

    ttk::button $tb.open    -text "Open File..."    -command ::TclAnalyzerGUI::open_file
    ttk::button $tb.example -text "Load Example"    -command ::TclAnalyzerGUI::load_example
    ttk::button $tb.analyze -text "Analyze (F5)"    -command ::TclAnalyzerGUI::run_analysis
    ttk::button $tb.export  -text "Export Report..." -command ::TclAnalyzerGUI::export_report
    ttk::button $tb.clear   -text "Clear"           -command ::TclAnalyzerGUI::clear_all

    pack $tb.open $tb.example $tb.analyze $tb.export $tb.clear -side left -padx 3

    ttk::separator $tb.sep -orient vertical
    pack $tb.sep -side left -fill y -padx 8

    ttk::label $tb.flbl -text "Filter:" -background "#f3f4f6"
    ttk::combobox $tb.filter -state readonly -width 18 \
        -values {"All Severities" "Errors & Warnings" "Errors Only"} \
        -textvariable ::TclAnalyzerGUI::filter_combo_var
    set ::TclAnalyzerGUI::filter_combo_var "All Severities"
    bind $tb.filter <<ComboboxSelected>> ::TclAnalyzerGUI::apply_filter

    pack $tb.flbl $tb.filter -side left -padx 3

    # --- Metrics Summary Bar ---
    set mbar [frame .metrics -bg "#e5e7eb" -padx 10 -pady 5]
    pack $mbar -side top -fill x

    set w_lbl_lines [label $mbar.lines -text "Lines: 0"    -bg "#ffffff" -fg "#1f2937" -padx 8 -pady 2 -relief flat -font {SegoeUI 9 bold}]
    set w_lbl_code  [label $mbar.code  -text "Code: 0"     -bg "#ffffff" -fg "#1f2937" -padx 8 -pady 2 -relief flat -font {SegoeUI 9 bold}]
    set w_lbl_procs [label $mbar.procs -text "Procs: 0" -bg "#ffffff" -fg "#1f2937" -padx 8 -pady 2 -relief flat -font {SegoeUI 9 bold}]
    set w_lbl_err   [label $mbar.err   -text "Errors: 0"   -bg "#fee2e2" -fg "#991b1b" -padx 8 -pady 2 -relief flat -font {SegoeUI 9 bold}]
    set w_lbl_warn  [label $mbar.warn  -text "Warnings: 0" -bg "#fef3c7" -fg "#92400e" -padx 8 -pady 2 -relief flat -font {SegoeUI 9 bold}]
    set w_lbl_info  [label $mbar.info  -text "Info: 0"     -bg "#dbeafe" -fg "#1e40af" -padx 8 -pady 2 -relief flat -font {SegoeUI 9 bold}]

    pack $w_lbl_lines $w_lbl_code $w_lbl_procs $w_lbl_err $w_lbl_warn $w_lbl_info -side left -padx 4

    # --- Main Vertical PanedWindow ---
    set pw [ttk::panedwindow .mainpane -orient vertical]
    pack $pw -side top -fill both -expand 1 -padx 6 -pady 4

    # === Top Pane: Source Editor with Line Numbers ===
    set ed_frame [ttk::frame $pw.editor]
    $pw add $ed_frame -weight 3

    set w_linenum [text $ed_frame.linenum -width 5 -padx 4 -takefocus 0 -borderwidth 0 \
        -background "#f3f4f6" -foreground "#6b7280" -state disabled -font $mono_font -wrap none]
    set w_code [text $ed_frame.code -undo 1 -wrap none -font $mono_font \
        -background "#ffffff" -foreground "#111827" -insertbackground "#111827" \
        -borderwidth 1 -relief solid -padx 6 -pady 4 \
        -xscrollcommand [list $ed_frame.xsb set] \
        -yscrollcommand ::TclAnalyzerGUI::on_code_yscroll]

    set ed_ysb [ttk::scrollbar $ed_frame.ysb -orient vertical   -command ::TclAnalyzerGUI::on_sb_yview]
    set ed_xsb [ttk::scrollbar $ed_frame.xsb -orient horizontal -command [list $w_code xview]]

    grid $w_linenum -row 0 -column 0 -sticky ns
    grid $w_code    -row 0 -column 1 -sticky nsew
    grid $ed_ysb    -row 0 -column 2 -sticky ns
    grid $ed_xsb    -row 1 -column 1 -sticky ew
    grid rowconfigure    $ed_frame 0 -weight 1
    grid columnconfigure $ed_frame 1 -weight 1

    # Highlight tags in code editor
    $w_code tag configure tag_INFO    -background "#eff6ff"
    $w_code tag configure tag_WARNING -background "#fffbeb"
    $w_code tag configure tag_ERROR   -background "#fef2f2"
    $w_code tag configure tag_FOCUS   -background "#fde68a"
    $w_code tag raise tag_FOCUS

    # Bindings for line numbers and cursor updates
    bind $w_code <KeyRelease>       ::TclAnalyzerGUI::on_editor_change
    bind $w_code <ButtonRelease-1>  ::TclAnalyzerGUI::update_cursor_pos
    bind $w_code <<Modified>>       ::TclAnalyzerGUI::on_editor_change
    bind $w_linenum <MouseWheel>    {break}

    # === Bottom Pane: Analysis Results Notebook ===
    set w_notebook [ttk::notebook $pw.nb]
    $pw add $w_notebook -weight 2

    # Tab 1: Issues Treeview
    set tab_issues [ttk::frame $w_notebook.issues]
    $w_notebook add $tab_issues -text "Issues (0)"

    set w_issues_tree [ttk::treeview $tab_issues.tree \
        -columns {severity line rule proc message} -show headings -selectmode browse \
        -yscrollcommand [list $tab_issues.ysb set] \
        -xscrollcommand [list $tab_issues.xsb set]]

    $w_issues_tree heading severity -text "Severity"  -anchor w
    $w_issues_tree heading line     -text "Line"      -anchor center
    $w_issues_tree heading rule     -text "Rule ID"   -anchor w
    $w_issues_tree heading proc     -text "Scope"     -anchor w
    $w_issues_tree heading message  -text "Message"   -anchor w

    $w_issues_tree column severity -width 90  -minwidth 75  -stretch 0 -anchor w
    $w_issues_tree column line     -width 65  -minwidth 50  -stretch 0 -anchor center
    $w_issues_tree column rule     -width 150 -minwidth 110 -stretch 0 -anchor w
    $w_issues_tree column proc     -width 150 -minwidth 100 -stretch 0 -anchor w
    $w_issues_tree column message  -width 580 -minwidth 200 -stretch 1 -anchor w

    $w_issues_tree tag configure ERROR   -foreground "#991b1b" -background "#fef2f2"
    $w_issues_tree tag configure WARNING -foreground "#92400e" -background "#fffbeb"
    $w_issues_tree tag configure INFO    -foreground "#1e40af" -background "#eff6ff"

    set iss_ysb [ttk::scrollbar $tab_issues.ysb -orient vertical   -command [list $w_issues_tree yview]]
    set iss_xsb [ttk::scrollbar $tab_issues.xsb -orient horizontal -command [list $w_issues_tree xview]]

    grid $w_issues_tree -row 0 -column 0 -sticky nsew
    grid $iss_ysb       -row 0 -column 1 -sticky ns
    grid $iss_xsb       -row 1 -column 0 -sticky ew
    grid rowconfigure    $tab_issues 0 -weight 1
    grid columnconfigure $tab_issues 0 -weight 1

    bind $w_issues_tree <<TreeviewSelect>> ::TclAnalyzerGUI::on_issue_select
    bind $w_issues_tree <Double-1>         ::TclAnalyzerGUI::on_issue_select

    # Tab 2: Procedures & Complexity
    set tab_procs [ttk::frame $w_notebook.procs]
    $w_notebook add $tab_procs -text "Procedures (0)"

    set w_procs_tree [ttk::treeview $tab_procs.tree \
        -columns {name line lines args_count params complexity nesting} -show headings -selectmode browse \
        -yscrollcommand [list $tab_procs.ysb set]]

    $w_procs_tree heading name       -text "Procedure Name" -anchor w
    $w_procs_tree heading line       -text "Def Line"       -anchor center
    $w_procs_tree heading lines      -text "Body Lines"     -anchor center
    $w_procs_tree heading args_count -text "Args"           -anchor center
    $w_procs_tree heading params     -text "Parameters"     -anchor w
    $w_procs_tree heading complexity -text "Complexity"     -anchor center
    $w_procs_tree heading nesting    -text "Max Nesting"    -anchor center

    $w_procs_tree column name       -width 200 -anchor w
    $w_procs_tree column line       -width 80  -anchor center
    $w_procs_tree column lines      -width 90  -anchor center
    $w_procs_tree column args_count -width 70  -anchor center
    $w_procs_tree column params     -width 280 -anchor w
    $w_procs_tree column complexity -width 100 -anchor center
    $w_procs_tree column nesting    -width 100 -anchor center

    set pr_ysb [ttk::scrollbar $tab_procs.ysb -orient vertical -command [list $w_procs_tree yview]]
    grid $w_procs_tree -row 0 -column 0 -sticky nsew
    grid $pr_ysb       -row 0 -column 1 -sticky ns
    grid rowconfigure    $tab_procs 0 -weight 1
    grid columnconfigure $tab_procs 0 -weight 1

    bind $w_procs_tree <<TreeviewSelect>> ::TclAnalyzerGUI::on_proc_select

    # Tab 3: Text Report
    set tab_rep [ttk::frame $w_notebook.report]
    $w_notebook add $tab_rep -text "Text Report"

    set w_report_text [text $tab_rep.txt -wrap none -font $mono_font -state disabled \
        -background "#f9fafb" -foreground "#111827" -padx 8 -pady 6 \
        -yscrollcommand [list $tab_rep.ysb set] \
        -xscrollcommand [list $tab_rep.xsb set]]
    set rep_ysb [ttk::scrollbar $tab_rep.ysb -orient vertical   -command [list $w_report_text yview]]
    set rep_xsb [ttk::scrollbar $tab_rep.xsb -orient horizontal -command [list $w_report_text xview]]

    grid $w_report_text -row 0 -column 0 -sticky nsew
    grid $rep_ysb       -row 0 -column 1 -sticky ns
    grid $rep_xsb       -row 1 -column 0 -sticky ew
    grid rowconfigure    $tab_rep 0 -weight 1
    grid columnconfigure $tab_rep 0 -weight 1

    # --- Status Bar ---
    set sb [ttk::frame .statusbar -padding {8 4}]
    pack $sb -side bottom -fill x
    ttk::label $sb.msg -textvariable ::TclAnalyzerGUI::status_text -anchor w
    ttk::label $sb.pos -textvariable ::TclAnalyzerGUI::cursor_pos  -anchor e -width 16
    pack $sb.msg -side left -fill x -expand 1
    pack $sb.pos -side right

    # Global keyboard shortcuts
    bind . <F5>        ::TclAnalyzerGUI::run_analysis
    bind . <Control-r> ::TclAnalyzerGUI::run_analysis
    bind . <Control-o> ::TclAnalyzerGUI::open_file

    update_line_numbers
}

# ------------------------------------------------------------------------------
# Scroll & Line Number Synchronization
# ------------------------------------------------------------------------------
proc ::TclAnalyzerGUI::on_code_yscroll {first last} {
    variable w_linenum
    .mainpane.editor.ysb set $first $last
    $w_linenum yview moveto $first
}

proc ::TclAnalyzerGUI::on_sb_yview {args} {
    variable w_code
    variable w_linenum
    $w_code yview {*}$args
    $w_linenum yview {*}$args
}

proc ::TclAnalyzerGUI::update_line_numbers {} {
    variable w_code
    variable w_linenum

    set total_lines [lindex [split [$w_code index "end-1c"] "."] 0]
    if {$total_lines eq "" || $total_lines < 1} {
        set total_lines 1
    }

    set nums {}
    for {set i 1} {$i <= $total_lines} {incr i} {
        lappend nums $i
    }

    $w_linenum configure -state normal
    $w_linenum delete 1.0 end
    $w_linenum insert 1.0 [join $nums "\n"]
    $w_linenum configure -state disabled

    # Sync scroll position
    lassign [$w_code yview] first _
    $w_linenum yview moveto $first
}

proc ::TclAnalyzerGUI::update_cursor_pos {} {
    variable w_code
    variable cursor_pos
    set idx [$w_code index insert]
    lassign [split $idx "."] ln col
    set cursor_pos "Ln $ln, Col [expr {$col + 1}]"
}

proc ::TclAnalyzerGUI::on_editor_change {} {
    variable w_code
    $w_code edit modified 0
    update_line_numbers
    update_cursor_pos
}

# ------------------------------------------------------------------------------
# Actions
# ------------------------------------------------------------------------------
proc ::TclAnalyzerGUI::load_source_into_editor {content {filepath ""}} {
    variable w_code
    variable current_file
    variable status_text

    set current_file $filepath
    $w_code delete 1.0 end
    $w_code insert 1.0 $content
    $w_code edit reset
    $w_code edit modified 0
    update_line_numbers
    update_cursor_pos

    if {$filepath ne ""} {
        wm title . "Tcl Source Code Static Analyzer - [file tail $filepath]"
        set status_text "Loaded: $filepath"
    } else {
        wm title . "Tcl Source Code Static Analyzer - Example Buffer"
        set status_text "Loaded sample Tcl code."
    }
}

proc ::TclAnalyzerGUI::open_file {{filepath ""}} {
    if {$filepath eq ""} {
        set filepath [tk_getOpenFile \
            -title "Open Tcl Source File" \
            -filetypes {{"Tcl Scripts" {.tcl .tk .tm}} {"All Files" {*}}}]
    }
    if {$filepath eq ""} return

    if {[catch {
        set fh [open $filepath r]
        fconfigure $fh -encoding utf-8
        set content [read $fh]
        close $fh
    } err]} {
        tk_messageBox -icon error -title "Open Error" -message "Could not read file:\n$err"
        return
    }

    load_source_into_editor $content $filepath
    run_analysis
}

proc ::TclAnalyzerGUI::load_example {} {
    set script_dir [file dirname [file normalize [info script]]]
    set sample_path [file join $script_dir "example_sample.tcl"]
    if {[file exists $sample_path]} {
        open_file $sample_path
    } else {
        load_source_into_editor [sample_code] ""
        run_analysis
    }
}

proc ::TclAnalyzerGUI::clear_all {} {
    variable w_code
    variable w_issues_tree
    variable w_procs_tree
    variable w_report_text
    variable w_notebook
    variable current_file
    variable last_result
    variable status_text

    set current_file ""
    set last_result {}
    $w_code delete 1.0 end
    foreach tag {tag_INFO tag_WARNING tag_ERROR tag_FOCUS} {
        $w_code tag remove $tag 1.0 end
    }
    $w_issues_tree delete [$w_issues_tree children {}]
    $w_procs_tree  delete [$w_procs_tree children {}]

    $w_report_text configure -state normal
    $w_report_text delete 1.0 end
    $w_report_text configure -state disabled

    $w_notebook tab 0 -text "Issues (0)"
    $w_notebook tab 1 -text "Procedures (0)"

    update_metrics_bar 0 0 0 0 0 0
    update_line_numbers
    wm title . "Tcl Source Code Static Analyzer"
    set status_text "Cleared."
}

proc ::TclAnalyzerGUI::update_metrics_bar {total_l code_l procs_c err_c warn_c info_c} {
    variable w_lbl_lines
    variable w_lbl_code
    variable w_lbl_procs
    variable w_lbl_err
    variable w_lbl_warn
    variable w_lbl_info

    $w_lbl_lines configure -text "Lines: $total_l"
    $w_lbl_code  configure -text "Code: $code_l"
    $w_lbl_procs configure -text "Procs: $procs_c"
    $w_lbl_err   configure -text "Errors: $err_c"
    $w_lbl_warn  configure -text "Warnings: $warn_c"
    $w_lbl_info  configure -text "Info: $info_c"
}

proc ::TclAnalyzerGUI::run_analysis {} {
    variable w_code
    variable w_procs_tree
    variable w_report_text
    variable w_notebook
    variable current_file
    variable last_result
    variable status_text

    set source_text [$w_code get 1.0 "end-1c"]
    if {[string trim $source_text] eq ""} {
        set status_text "Nothing to analyze: editor is empty."
        return
    }

    set last_result [::TclAnalyzer::analyze_source $source_text]

    set metrics [dict get $last_result metrics]
    set counts  [dict get $last_result counts]
    set procs   [dict get $last_result procs]

    update_metrics_bar \
        [dict get $metrics total_lines] \
        [dict get $metrics code_lines] \
        [dict get $metrics proc_count] \
        [dict get $counts error] \
        [dict get $counts warning] \
        [dict get $counts info]

    # Populate Issues + highlight editor lines
    populate_issues_view

    # Populate Procedures tab
    $w_procs_tree delete [$w_procs_tree children {}]
    foreach p $procs {
        $w_procs_tree insert {} end -values [list \
            [dict get $p name] \
            [dict get $p line] \
            [dict get $p lines] \
            [dict get $p args_count] \
            [join [dict get $p args] ", "] \
            [dict get $p complexity] \
            [dict get $p nesting]]
    }
    $w_notebook tab 1 -text "Procedures ([llength $procs])"

    # Populate Report tab
    set label [expr {$current_file ne "" ? $current_file : "<Editor Buffer>"}]
    set report [::TclAnalyzer::format_report $last_result $label]
    $w_report_text configure -state normal
    $w_report_text delete 1.0 end
    $w_report_text insert 1.0 $report
    $w_report_text configure -state disabled

    set elapsed [dict get $metrics elapsed_ms]
    set total_iss [dict get $counts total]
    set status_text "Analysis complete in ${elapsed} ms: $total_iss issue(s) found."
}

proc ::TclAnalyzerGUI::apply_filter {} {
    variable filter_combo_var
    variable filter_mode

    switch -- $filter_combo_var {
        "All Severities"    { set filter_mode "ALL" }
        "Errors & Warnings" { set filter_mode "WARN_UP" }
        "Errors Only"       { set filter_mode "ERR_ONLY" }
    }
    populate_issues_view
}

proc ::TclAnalyzerGUI::populate_issues_view {} {
    variable w_code
    variable w_issues_tree
    variable w_notebook
    variable last_result
    variable filter_mode

    $w_issues_tree delete [$w_issues_tree children {}]
    foreach tag {tag_INFO tag_WARNING tag_ERROR tag_FOCUS} {
        $w_code tag remove $tag 1.0 end
    }

    if {$last_result eq ""} return

    set issues [dict get $last_result issues]
    set shown 0

    foreach iss $issues {
        set sev  [dict get $iss severity]
        set line [dict get $iss line]
        set rule [dict get $iss rule]
        set scope [dict get $iss proc_name]
        if {$scope eq ""} { set scope "<top-level>" }
        set msg  [dict get $iss message]

        if {$filter_mode eq "ERR_ONLY" && $sev ne "ERROR"} continue
        if {$filter_mode eq "WARN_UP"  && $sev eq "INFO"}  continue

        $w_issues_tree insert {} end -tags [list $sev] -values [list $sev $line $rule $scope $msg]
        incr shown

        # Highlight line in code editor (higher severity wins if multiple on same line)
        $w_code tag add "tag_$sev" "${line}.0" "${line}.0 lineend +1c"
    }

    $w_code tag raise tag_WARNING
    $w_code tag raise tag_ERROR
    $w_code tag raise tag_FOCUS

    $w_notebook tab 0 -text "Issues ($shown)"
}

proc ::TclAnalyzerGUI::jump_to_line {line} {
    variable w_code
    if {![string is integer -strict $line] || $line < 1} return

    $w_code tag remove tag_FOCUS 1.0 end
    $w_code tag add tag_FOCUS "${line}.0" "${line}.0 lineend +1c"
    $w_code mark set insert "${line}.0"
    $w_code see "${line}.0"
    update_cursor_pos
    lassign [$w_code yview] first _
    variable w_linenum
    $w_linenum yview moveto $first
}

proc ::TclAnalyzerGUI::on_issue_select {} {
    variable w_issues_tree
    set sel [$w_issues_tree selection]
    if {$sel eq ""} return
    set vals [$w_issues_tree item [lindex $sel 0] -values]
    set line [lindex $vals 1]
    jump_to_line $line
}

proc ::TclAnalyzerGUI::on_proc_select {} {
    variable w_procs_tree
    set sel [$w_procs_tree selection]
    if {$sel eq ""} return
    set vals [$w_procs_tree item [lindex $sel 0] -values]
    set line [lindex $vals 1]
    jump_to_line $line
}

proc ::TclAnalyzerGUI::export_report {} {
    variable last_result
    variable w_report_text
    if {$last_result eq ""} {
        tk_messageBox -icon info -title "Export Report" -message "Run an analysis first before exporting."
        return
    }
    set outpath [tk_getSaveFile \
        -title "Save Analysis Report" \
        -defaultextension ".txt" \
        -initialfile "tcl_analysis_report.txt" \
        -filetypes {{"Text Files" {.txt}} {"All Files" {*}}}]
    if {$outpath eq ""} return

    if {[catch {
        set fh [open $outpath w]
        fconfigure $fh -encoding utf-8
        puts $fh [$w_report_text get 1.0 "end-1c"]
        close $fh
    } err]} {
        tk_messageBox -icon error -title "Export Error" -message "Failed to save report:\n$err"
        return
    }
    variable status_text
    set status_text "Report saved to: $outpath"
}

# ------------------------------------------------------------------------------
# Launch GUI
# ------------------------------------------------------------------------------
::TclAnalyzerGUI::build_ui

if {[llength $argv] >= 1 && [file exists [lindex $argv 0]]} {
    ::TclAnalyzerGUI::open_file [lindex $argv 0]
}
