#import <AppKit/AppKit.h>

BOOL RegisterTouchBarItem(NSCustomTouchBarItem *item);
BOOL ShowSystemTouchBar(NSTouchBar *bar, NSCustomTouchBarItem *item);
void HideSystemTouchBar(NSTouchBar *bar);
void UnregisterTouchBarItem(NSCustomTouchBarItem *item);
