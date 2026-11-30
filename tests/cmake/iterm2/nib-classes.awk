# nib-classes.awk -- reads a compiled nib's keyed archive as `plutil -convert xml1 -o - <keyedobjects.nib>` writes
# it, and prints, one per line, each class name the nib asks the runtime for by name: an NSClassSwapper's
# NSClassName (a custom class set on an object the nib makes, kept only where it differs from the
# NSOriginalClassName it stands in for), and an NSCustomObject's NSClassName, except the nib's NSRoot (its File's
# Owner, which the loader passes in) and NSApplication (the Application placeholder).
# platform: plutil writes each $objects element at two tabs, a dictionary's keys at three, and a CF$UID reference's
#           integer at four, on 10.9 as on a modern macOS; an archive references objects by index into $objects.
BEGIN { inobj = 0; idx = -1; key = ""; root = -1 }
/^\t<key>\$objects<\/key>$/ { inobj = 1; next }
inobj == 1 && /^\t<array>$/ { inobj = 2; next }
inobj == 2 && /^\t<\/array>$/ { inobj = 3; next }
inobj != 2 { next }
/^\t\t<[^\/]/ {
  idx++; key = ""
  if (match($0, /^\t\t<string>.*<\/string>$/)) { s = $0; sub(/^\t\t<string>/, "", s); sub(/<\/string>$/, "", s); str[idx] = s }
  next
}
/^\t\t\t<key>.*<\/key>$/ { key = $0; sub(/^\t\t\t<key>/, "", key); sub(/<\/key>$/, "", key); next }
/^\t\t\t<string>.*<\/string>$/ && key == "$classname" {
  s = $0; sub(/^\t\t\t<string>/, "", s); sub(/<\/string>$/, "", s); classname[idx] = s; key = ""; next
}
/^\t\t\t\t<integer>[0-9]+<\/integer>$/ && key != "" {
  n = $0; gsub(/[^0-9]/, "", n); uid[idx, key] = n + 0
  if (key == "NSRoot") root = n + 0
  key = ""; next
}
END {
  for (i = 0; i <= idx; i++) {
    if (!((i, "$class") in uid)) continue
    c = classname[uid[i, "$class"]]
    if (!((i, "NSClassName") in uid)) continue
    name = str[uid[i, "NSClassName"]]
    if (c == "NSClassSwapper") {
      if ((i, "NSOriginalClassName") in uid && str[uid[i, "NSOriginalClassName"]] == name) continue
      print name
    } else if (c == "NSCustomObject") {
      if (i == root || name == "NSApplication") continue
      print name
    }
  }
}
