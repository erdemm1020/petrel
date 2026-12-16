#import "webview.h"

@implementation PWebView {
  NSPoint _menuPoint;
}

- (void)willOpenMenu:(NSMenu *)menu withEvent:(NSEvent *)event {
  [super willOpenMenu:menu withEvent:event];
  if (!_onInspect) return;
  _menuPoint = [self convertPoint:event.locationInWindow fromView:nil];
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItemWithTitle:@"Inspecter l’élément" action:@selector(inspectClicked:) keyEquivalent:@""].target = self;
}

- (void)inspectClicked:(id)sender {
  if (_onInspect) _onInspect(_menuPoint);
}

@end
