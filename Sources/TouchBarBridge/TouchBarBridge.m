#import "TouchBarBridge.h"
#import <dlfcn.h>
#import <objc/message.h>

typedef void (*PresenceFn)(NSString *, BOOL);
typedef void (*CloseBoxFn)(BOOL);

static PresenceFn gPresence;
static CloseBoxFn gCloseBox;

static SEL AddSel(void) { return NSSelectorFromString(@"addSystemTrayItem:"); }
static SEL RemoveSel(void) { return NSSelectorFromString(@"removeSystemTrayItem:"); }
static SEL DismissSel(void) { return NSSelectorFromString(@"dismissSystemModalTouchBar:"); }
static SEL PresentSel(void) { return NSSelectorFromString(@"presentSystemModalTouchBar:placement:systemTrayItemIdentifier:"); }

/// 0 = app region only, Control Strip stays. 1 = also covers the Control Strip.
static const long long kPlacementKeepsControlStrip = 0, kPlacementWhole = 1;

static BOOL Guarded(NS_NOESCAPE dispatch_block_t block) {
    @try {
        block();
        return YES;
    } @catch (NSException *e) {
        NSLog(@"TouchBarBridge: private call failed: %@", e.name);
        return NO;
    }
}

static void LoadSymbols(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY);
        if (!h) return;
        gPresence = (PresenceFn)dlsym(h, "DFRElementSetControlStripPresenceForIdentifier");
        gCloseBox = (CloseBoxFn)dlsym(h, "DFRSystemModalShowsCloseBoxWhenFrontMost");
    });
}

@implementation TBBridge

+ (NSArray<NSString *> *)missingSymbols {
    LoadSymbols();
    NSMutableArray *missing = [NSMutableArray array];
    if (![NSTouchBarItem respondsToSelector:AddSel()]) [missing addObject:NSStringFromSelector(AddSel())];
    if (![NSTouchBarItem respondsToSelector:RemoveSel()]) [missing addObject:NSStringFromSelector(RemoveSel())];
    if (![NSTouchBar respondsToSelector:PresentSel()]) [missing addObject:NSStringFromSelector(PresentSel())];
    if (![NSTouchBar respondsToSelector:DismissSel()]) [missing addObject:NSStringFromSelector(DismissSel())];
    if (!gPresence) [missing addObject:@"DFRElementSetControlStripPresenceForIdentifier"];
    return missing;
}

+ (BOOL)isSupported {
    static BOOL supported;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ supported = self.missingSymbols.count == 0; });
    return supported;
}

+ (BOOL)addTrayItem:(NSTouchBarItem *)item {
    if (!self.isSupported) return NO;
    return Guarded(^{
        ((void (*)(id, SEL, id))objc_msgSend)(NSTouchBarItem.class, AddSel(), item);
        gPresence(item.identifier, YES);
    });
}

+ (BOOL)reclaimSlotForTrayItem:(NSTouchBarItem *)item {
    if (!self.isSupported) return NO;
    return Guarded(^{ gPresence(item.identifier, YES); });
}

+ (BOOL)removeTrayItem:(NSTouchBarItem *)item {
    if (!self.isSupported) return NO;
    return Guarded(^{
        gPresence(item.identifier, NO);
        ((void (*)(id, SEL, id))objc_msgSend)(NSTouchBarItem.class, RemoveSel(), item);
    });
}

+ (BOOL)presentBar:(NSTouchBar *)bar identifier:(NSTouchBarItemIdentifier)identifier {
    return [self presentBar:bar identifier:identifier placement:kPlacementKeepsControlStrip];
}

+ (BOOL)presentWholeBar:(NSTouchBar *)bar identifier:(NSTouchBarItemIdentifier)identifier {
    return [self presentBar:bar identifier:identifier placement:kPlacementWhole];
}

+ (BOOL)presentBar:(NSTouchBar *)bar identifier:(NSTouchBarItemIdentifier)identifier placement:(long long)placement {
    if (!self.isSupported) return NO;
    return Guarded(^{
        if (gCloseBox) gCloseBox(NO); // optional: the bars bring their own way out
        ((void (*)(id, SEL, id, long long, id))objc_msgSend)(
            NSTouchBar.class, PresentSel(), bar, placement, identifier);
    });
}

+ (BOOL)dismissBar:(NSTouchBar *)bar {
    if (!self.isSupported) return NO;
    return Guarded(^{
        ((void (*)(id, SEL, id))objc_msgSend)(NSTouchBar.class, DismissSel(), bar);
    });
}

@end
