#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Thin wrapper around the private system-tray / system-modal Touch Bar calls.
/// Everything is looked up at runtime. A missing symbol makes a call return NO; it never crashes.
/// Main thread only.
NS_SWIFT_UI_ACTOR
@interface TBBridge : NSObject

/// YES when every call that the presenter depends on exists on this macOS version.
@property (class, nonatomic, readonly, getter=isSupported) BOOL supported;
/// Names of required symbols that are missing (empty when supported).
@property (class, nonatomic, readonly) NSArray<NSString *> *missingSymbols;

/// macOS gives one custom item a fixed slot of about 56 x 30 points, whatever width it asks for.
+ (BOOL)addTrayItem:(NSTouchBarItem *)item;
+ (BOOL)removeTrayItem:(NSTouchBarItem *)item;

/// The strip has one such slot for all apps, and Apple's Now Playing item uses it too.
/// Takes the slot back if it was lost; does nothing while we hold it.
+ (BOOL)reclaimSlotForTrayItem:(NSTouchBarItem *)item;

/// Presents in the app region; the Control Strip keeps its place.
/// `identifier` must differ from the tray item's: macOS otherwise hands the tray slot
/// to the next item and does not give it back after dismissal.
+ (BOOL)presentBar:(NSTouchBar *)bar identifier:(NSTouchBarItemIdentifier)identifier;
/// Presents over the whole Touch Bar, the Control Strip included.
+ (BOOL)presentWholeBar:(NSTouchBar *)bar identifier:(NSTouchBarItemIdentifier)identifier;
+ (BOOL)dismissBar:(NSTouchBar *)bar;

@end

NS_ASSUME_NONNULL_END
