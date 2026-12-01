#import "SystemTouchBar.h"
#import <dlfcn.h>

@interface NSTouchBarItem (ControlStrip)
+ (void)addSystemTrayItem:(NSTouchBarItem *)item;
+ (void)removeSystemTrayItem:(NSTouchBarItem *)item;
@end

@interface NSTouchBar (SystemPresentation)
+ (void)presentSystemModalTouchBar:(NSTouchBar *)bar systemTrayItemIdentifier:(NSTouchBarItemIdentifier)item;
+ (void)dismissSystemModalTouchBar:(NSTouchBar *)bar;
@end

static void (*setPresence)(NSString *, BOOL);

BOOL RegisterTouchBarItem(NSCustomTouchBarItem *item) {
    if (![NSTouchBarItem respondsToSelector:@selector(addSystemTrayItem:)]
        || ![NSTouchBar respondsToSelector:@selector(presentSystemModalTouchBar:systemTrayItemIdentifier:)]) {
        return NO;
    }
    void *framework = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY);
    if (!framework) return NO;
    setPresence = dlsym(framework, "DFRElementSetControlStripPresenceForIdentifier");
    if (!setPresence) return NO;
    void (*showClose)(BOOL) = dlsym(framework, "DFRSystemModalShowsCloseBoxWhenFrontMost");
    if (showClose) showClose(YES);
    [NSTouchBarItem addSystemTrayItem:item];
    setPresence(item.identifier, YES);
    return YES;
}

BOOL ShowSystemTouchBar(NSTouchBar *bar, NSCustomTouchBarItem *item) {
    if (!setPresence) return NO;
    [NSTouchBar presentSystemModalTouchBar:bar systemTrayItemIdentifier:item.identifier];
    return YES;
}

void HideSystemTouchBar(NSTouchBar *bar) {
    if ([NSTouchBar respondsToSelector:@selector(dismissSystemModalTouchBar:)]) {
        [NSTouchBar dismissSystemModalTouchBar:bar];
    }
}

void UnregisterTouchBarItem(NSCustomTouchBarItem *item) {
    if (setPresence) setPresence(item.identifier, NO);
    if ([NSTouchBarItem respondsToSelector:@selector(removeSystemTrayItem:)]) {
        [NSTouchBarItem removeSystemTrayItem:item];
    }
}
