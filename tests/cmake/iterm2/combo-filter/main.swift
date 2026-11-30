// main.swift -- iterm2_combo_filter: comboFilter, SearchableComboListView's list model filtering on 10.9, without its
// nib. The program is SearchableComboListView's own Swift sources (as the framework builds them) and this file, one
// module, because the list model's initializer, SearchableComboTableViewController(tableView:groups:), is internal
// to it: the framework shows Objective-C no way to make one but its nib, which 10.9 cannot load (BEHAVIOURS).
//   comboFilter  given a group of the items Alpha, Beta and Alphabet, the list shows all three; given the query
//                "alp" (its filter, as the list's search field sets it), exactly Alpha and Alphabet.
// Prints "iterm2_combo_filter: OK" and exits 0 when both hold; otherwise names what failed and exits 1.
import AppKit

var failures = 0
func expect(_ ok: Bool, _ what: String) {
  if !ok { print("FAIL: iterm2_combo_filter: \(what)"); failures += 1 }
}

let group = SearchableComboViewGroup("Letters", items: [
  SearchableComboViewItem("Alpha", tag: 1), SearchableComboViewItem("Beta", tag: 2),
  SearchableComboViewItem("Alphabet", tag: 3) ])
// The table as the nib holds it: a SearchableComboTableView in a scroll view, which the list lays itself out in.
let table = SearchableComboTableView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
scroll.documentView = table
let list = SearchableComboTableViewController(tableView: table, groups: [group])

// The item labels the list shows, in order: the rows its table may select (the others are group headings).
func listed() -> [String] {
  return (0..<list.numberOfRows(in: table)).compactMap { row in
    guard list.tableView(table, shouldSelectRow: row) else { return nil }
    return (list.tableView(table, viewFor: nil, row: row) as? NSTextField)?.stringValue ?? "?"
  }
}

let before = listed()
expect(before == ["Alpha", "Beta", "Alphabet"], "comboFilter: every item before a query (got \(before))")
list.filter = "alp"
let after = listed()
expect(after == ["Alpha", "Alphabet"], "comboFilter: \"alp\" keeps Alpha and Alphabet (got \(after))")
if failures != 0 { exit(1) }
print("iterm2_combo_filter: OK")
