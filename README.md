# Tcl Source Code Static Analyzer

A pure **Tcl 8.6** static source code analyzer with an interactive **Tk desktop GUI** and command-line interface (CLI). It inspects `.tcl` scripts **without executing them** to detect syntax errors, security risks, performance anti-patterns, variable scope bugs, and code quality metrics.

---

## Features

- **Structural Syntax Validation (`ERROR`)**
  - Detects unbalanced or unclosed curly braces (`{}`), square brackets (`[]`), and double quotes (`""`) with exact line numbers (`SYNTAX-BRACE`, `SYNTAX-BRACKET`, `SYNTAX-QUOTE`).
  - Flags malformed `proc` definitions (`PROC-SYNTAX`) and accidental single `=` inside conditions (`EXPR-SINGLE-EQ`).
- **Security, Performance & Correctness Checks (`WARNING`)**
  - `EXPR-UNBRACED` & `COND-UNBRACED`: Flags unbraced `expr`, `if`, `while`, and `for` expressions (prevents double-substitution code injection and enables Tcl bytecode compilation).
  - `STR-CMP-NUMERIC`: Flags numeric `==` / `!=` used with string literals (recommends `eq` / `ne`).
  - `EVAL-UNSAFE` & `EXEC-SHELL`: Flags dynamic variable interpolation in `eval` and shell `exec`.
  - `ARG-UNUSED` & `VAR-UNINIT`: Detects unused `proc` parameters and variables read before assignment.
  - `CODE-UNREACHABLE`: Detects dead code after `return`, `break`, `continue`, or `error`.
  - `PROC-DUPLICATE` & `NESTING-DEEP`: Flags duplicate procedure names and nesting depth > 4.
- **Maintainability & Metrics (`INFO`)**
  - Tracks total lines, code lines, comment lines, blank lines, and `proc` count.
  - Computes per-procedure body length, argument count, nesting depth, and cyclomatic complexity.
  - Flags unread local variables (`VAR-UNUSED`), `global` usage (`GLOBAL-USAGE`), procedures > 50 lines (`PROC-LONG`), lines > 100 chars (`LINE-LONG`), trailing whitespace (`TRAILING-WS`), and `TODO`/`FIXME`/`HACK`/`XXX` markers (`COMMENT-TODO`).
- **Interactive Tk GUI (`gui.tcl`)**
  - Synchronized line-numbered source editor with live editing and re-analysis (`F5` or `Ctrl+R`).
  - Color-coded issue highlighting in the editor (red for `ERROR`, amber for `WARNING`, blue for `INFO`).
  - Clickable **Issues** and **Procedures** tables that jump directly to the corresponding line.
  - Severity filter (`All Severities`, `Errors & Warnings`, `Errors Only`) and `.txt` report export.

---

## Project Files

| File | Description |
| :--- | :--- |
| `analyzer.tcl` | Core static analysis engine (`::TclAnalyzer`) and CLI tool |
| `gui.tcl` | Tk 8.6 graphical user interface |
| `example_sample.tcl` | Sample Tcl script with intentional bugs for quick testing |
| `test_analyzer.tcl` | Automated unit test suite for all core analyzer rules |
| `Tcl_Static_Analyzer_Report.pdf` | 8-page project report |
| `Tcl_Static_Analyzer_Front_Page.pdf` | Project report cover/front page |
| `Tcl_Static_Analyzer_Presentation_v2.pptx` | 8-slide project presentation |

---

## Requirements

- **Tcl/Tk 8.6 or newer** (e.g., ActiveTcl or Magicsplat Tcl/Tk on Windows, or `tcl` / `tk` on Linux/macOS).
- Zero external packages or third-party dependencies required.

---

## How to Run

Keep `analyzer.tcl`, `gui.tcl`, `example_sample.tcl`, and `test_analyzer.tcl` in the **same directory**.

### 1. Launch the Tk GUI

- **Windows File Explorer:** Double-click `gui.tcl` (open with `wish.exe` if prompted).
- **From Wish (`wish`) Console:**
  ```tcl
  cd C:/path/to/tcl-static-analyzer
  source gui.tcl
  ```
- **From Terminal / PowerShell / Command Prompt:**
  ```powershell
  cd path\to\tcl-static-analyzer
  wish gui.tcl
  ```
  To auto-open a file on startup:
  ```powershell
  wish gui.tcl example_sample.tcl
  ```

### 2. Run from Command Line (CLI)

Analyze any `.tcl` file and print a text report:
```powershell
tclsh analyzer.tcl example_sample.tcl
```
*(Exits with code `1` if `ERROR`-level findings are present, making it suitable for CI/CD checks.)*

### 3. Run Unit Tests

```powershell
tclsh test_analyzer.tcl
```

---

## Quick Example

### Input With Issues (`check_user`)
```tcl
proc check_user {role unused_id} {
    if {$role == "admin"} {
        set bonus [expr $score + 10]
        return $bonus
        puts "done"
    }
    if {$role = "guest"} { return 0 }
    return 1
}
```
Running the analyzer detects **6 issues** (`1 error, 5 warnings`):
- Line 1: `ARG-UNUSED` (`unused_id` never used)
- Line 2: `STR-CMP-NUMERIC` (`==` used with `"admin"`)
- Line 3: `EXPR-UNBRACED` (`expr` lacks `{...}`) and `VAR-UNINIT` (`$score` unassigned)
- Line 5: `CODE-UNREACHABLE` (`puts "done"` after `return`)
- Line 7: `EXPR-SINGLE-EQ` (`=` used instead of `==` or `eq`)

### Clean Input (`greet_user`)
```tcl
proc greet_user {name score} {
    set total [expr {$score + 10}]
    if {$name eq "admin"} {
        return "Admin $name - $total"
    }
    return "User $name - $total"
}
puts [greet_user "Alice" 5]
```
Result: **0 errors, 0 warnings, 0 info** (`No issues found. Clean code!`).
