// main.m -- iterm2_fixture: iTerm2's BetterFontPicker and SearchableComboListView frameworks, called from
// Objective-C through their generated headers, included as iTerm2's own Objective-C includes them. Checks:
//   fontListLoads  a BFPMainViewController's font-family data source (BFPFontListDataSource, its first
//                  systemFontDataSources) lists more than 0 families, Helvetica among them;
//   fontFilter     its filter "helv" leaves only names whose lowercase holds "helv", Helvetica still among them
//                  (MainViewController.swift's normalizedTokens, through localizedLowercase);
//   pickerViews    a BFPCompositeView, set to BFPCompositeViewModeFixedPitch as iTerm2's profile preferences set it,
//                  and a BFPMainViewController's view, loaded from the framework's MainViewController.nib (its table
//                  a BFPFontListTableView, its search field connected); with a usable window server session, both
//                  go into an offscreen window;
//   comboModel     iTermSearchableComboViewGroup and iTermSearchableComboViewItem made from Objective-C, and an
//                  iTermSearchableComboView made with them, as iTerm2's key-action editor makes it, whose selected tag
//                  is -1 before anything is selected;
//   comboViews     -selectItemWithTag:, as that editor calls it next, which loads SearchableComboView.nib and selects
//                  the item;
//   comboFilter    the combo's list, given the items Alpha, Beta and Alphabet and the query "alp" in its search field,
//                  keeps exactly Alpha and Alphabet.
// platform: SearchableComboView.nib archives an NSVisualEffectView subclass, and 10.9's AppKit has no
//           NSVisualEffectView, so the nib cannot load there: comboViews and comboFilter, which need it, run only
//           where the class exists, and otherwise print "skipped: <check>: ..." (BEHAVIOURS).
// platform: a window needs a window server session, decided as tests/objc/appkit_headless decides it
//           (CGSessionCopyCurrentDictionary: this user's, on the console); without one pickerViews prints
//           "skipped: pickerViews: window: no window server session".
// Prints "iterm2_fixture: OK" and exits 0 when everything it ran held; otherwise names each failed check and exits 1.
// platform: `expect`, as the 10.9 SDK's AssertMacros.h, which Cocoa includes, defines a `check` macro.
#import <Cocoa/Cocoa.h>
#import <BetterFontPicker/BetterFontPicker-Swift.h>
#import <SearchableComboListView/SearchableComboListView-Swift.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <unistd.h>

static int failures = 0;
static void expect(BOOL ok, const char *what) {
  if (!ok) { printf("FAIL: iterm2_fixture: %s\n", what); fflush(stdout); failures++; }
}

static BOOL haveWindowSession(void) {
  CFDictionaryRef session = CGSessionCopyCurrentDictionary();
  if (session == NULL) return NO;
  CFNumberRef uid = (CFNumberRef)CFDictionaryGetValue(session, kCGSessionUserIDKey);
  CFBooleanRef console = (CFBooleanRef)CFDictionaryGetValue(session, kCGSessionOnConsoleKey);
  int u = -1;
  BOOL ok = uid != NULL && CFNumberGetValue(uid, kCFNumberIntType, &u) && u == (int)getuid()
            && console != NULL && CFBooleanGetValue(console);
  CFRelease(session);
  return ok;
}

// A BFPMainViewController as its Swift init(nibName:bundle:) override makes one: from its own nib, whatever the
// arguments. The generated header marks -initWithNibName:bundle: unavailable on the Swift class (the override is
// not public), so it is sent as NSViewController's.
static BFPMainViewController *newMainViewController(void) {
  return (BFPMainViewController *)[(NSViewController *)[BFPMainViewController alloc] initWithNibName:nil bundle:nil];
}

static BOOL holdsHelvetica(NSArray<NSString *> *names) {
  return [names containsObject:@"Helvetica"];
}

static void fontListAndFilter(void) {
  BFPMainViewController *vc = newMainViewController();
  expect(vc != nil, "fontListLoads: a BFPMainViewController");
  id<BFPFontListDataSource> ds = [[vc systemFontDataSources] firstObject];
  expect(ds != nil && ![ds isSeparator], "fontListLoads: a font-family data source");
  if (ds == nil) return;
  NSArray<NSString *> *all = [ds names];
  expect([all count] > 0, "fontListLoads: more than 0 families");
  expect(holdsHelvetica(all), "fontListLoads: Helvetica");
  printf("fontListLoads: %lu families\n", (unsigned long)[all count]);

  [ds setFilter:@"helv"];
  NSArray<NSString *> *helv = [ds names];
  expect([[ds filter] isEqualToString:@"helv"], "fontFilter: the filter is kept");
  expect([helv count] > 0 && [helv count] < [all count], "fontFilter: some, not all, families");
  for (NSString *n in helv) {
    if ([[n lowercaseString] rangeOfString:@"helv"].location == NSNotFound) {
      printf("fontFilter: %s does not hold \"helv\"\n", [n UTF8String]);
      expect(NO, "fontFilter: only names holding \"helv\"");
      break;
    }
  }
  expect(holdsHelvetica(helv), "fontFilter: Helvetica");
}

static void pickerViews(void) {
  BFPCompositeView *cv = [[BFPCompositeView alloc] initWithFrame:NSMakeRect(0, 0, 400, 30)];
  expect(cv != nil && [cv affordance] != nil, "pickerViews: a BFPCompositeView with its affordance");
  [cv setMode:BFPCompositeViewModeFixedPitch];
  expect([cv mode] == BFPCompositeViewModeFixedPitch, "pickerViews: fixed-pitch mode");

  BFPMainViewController *vc = newMainViewController();
  NSView *v = [vc view];
  expect(v != nil, "pickerViews: the main view controller's view, from MainViewController.nib");
  expect([[vc tableView] isKindOfClass:[BFPFontListTableView class]], "pickerViews: the nib's BFPFontListTableView");
  expect([vc searchField] != nil, "pickerViews: the nib's search field");
  if (v == nil || cv == nil) return;

  if (!haveWindowSession()) {
    printf("skipped: pickerViews: window: no window server session\n");
    return;
  }
  expect([NSApplication sharedApplication] != nil, "pickerViews: sharedApplication");
  NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 400) styleMask:NSBorderlessWindowMask
                                              backing:NSBackingStoreBuffered defer:YES];
  [w setReleasedWhenClosed:NO];
  [[w contentView] addSubview:cv];
  [[w contentView] addSubview:v];
  expect([cv window] == w && [v window] == w, "pickerViews: both views in the offscreen window");
  [w close];
}

static iTermSearchableComboView *newCombo(void) {
  NSArray<iTermSearchableComboViewItem *> *items = @[
    [[iTermSearchableComboViewItem alloc] initWithLabel:@"Alpha" tag:1],
    [[iTermSearchableComboViewItem alloc] initWithLabel:@"Beta" tag:2],
    [[iTermSearchableComboViewItem alloc] initWithLabel:@"Alphabet" tag:3] ];
  iTermSearchableComboViewGroup *group = [[iTermSearchableComboViewGroup alloc] initWithLabel:@"Letters" items:items];
  if (group == nil) return nil;
  return [[iTermSearchableComboView alloc] initWithGroups:@[ group ]];
}

static void comboModel(void) {
  iTermSearchableComboView *combo = newCombo();
  expect(combo != nil && [combo isKindOfClass:[NSPopUpButton class]], "comboModel: an iTermSearchableComboView");
  expect([combo selectedTag] == -1, "comboModel: nothing selected yet");
}

// The item labels the combo's list shows, in order (its table's data source and delegate, the list's own): rows the
// table may select are items, the others group headings.
static NSArray<NSString *> *listedItems(NSTableView *tv) {
  NSMutableArray<NSString *> *r = [NSMutableArray array];
  id<NSTableViewDataSource> src = [tv dataSource];
  id<NSTableViewDelegate> del = [tv delegate];
  NSInteger n = [src numberOfRowsInTableView:tv];
  for (NSInteger i = 0; i < n; i++) {
    if (![del tableView:tv shouldSelectRow:i]) continue;
    NSView *cell = [del tableView:tv viewForTableColumn:nil row:i];
    [r addObject:[cell isKindOfClass:[NSTextField class]] ? [(NSTextField *)cell stringValue] : @"?"];
  }
  return r;
}

static void comboViewsAndFilter(void) {
  if (NSClassFromString(@"NSVisualEffectView") == Nil) {
    printf("skipped: comboViews: SearchableComboView.nib needs NSVisualEffectView, which this OS lacks\n");
    printf("skipped: comboFilter: the list is made by SearchableComboView.nib, which needs NSVisualEffectView\n");
    return;
  }
  iTermSearchableComboView *combo = newCombo();
  if (combo == nil) return;
  expect([combo selectItemWithTag:3], "comboViews: selectItemWithTag:");
  expect([combo selectedTag] == 3, "comboViews: the selected tag");
  expect([[combo title] isEqualToString:@"Alphabet"], "comboViews: the selected item's title");

  // The list's view controller, the Swift stored property the combo's list is shown by; its outlets, from the nib,
  // are Objective-C properties.
  Ivar iv = class_getInstanceVariable([combo class], "listViewController");
  expect(iv != NULL, "comboFilter: the combo's listViewController");
  if (iv == NULL) return;
  NSViewController<NSTextFieldDelegate> *list = object_getIvar(combo, iv);
  NSSearchField *field = [list valueForKey:@"searchField"];
  NSTableView *table = [list valueForKey:@"tableView"];
  expect(field != nil && table != nil, "comboFilter: the list's search field and table");
  if (field == nil || table == nil) return;
  NSArray<NSString *> *before = listedItems(table);
  expect([before isEqualToArray:(@[ @"Alpha", @"Beta", @"Alphabet" ])], "comboFilter: every item before a query");
  // Typing in the search field, without the panel: the list tells its delegate (the combo, which would move its
  // panel, which is not on screen) its new height, so it has none here.
  [list setValue:nil forKey:@"delegate"];
  [field setStringValue:@"alp"];
  [list controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
  NSArray<NSString *> *after = listedItems(table);
  expect([after isEqualToArray:(@[ @"Alpha", @"Alphabet" ])], "comboFilter: \"alp\" keeps Alpha and Alphabet");
}

int main(void) {
  @autoreleasepool {
    fontListAndFilter();
    pickerViews();
    comboModel();
    comboViewsAndFilter();
    if (failures != 0) return 1;
    printf("iterm2_fixture: OK\n");
  }
  return 0;
}
