#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>

static NSString *const Domain=@"uk.local.waosversion";
static NSString *logLocation(void) {
    Class cls=NSClassFromString(@"LSApplicationProxy");
    SEL lookup=NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (![cls respondsToSelector:lookup]) return nil;
    id proxy=((id(*)(id,SEL,id))objc_msgSend)(cls,lookup,@"net.whatsapp.WhatsApp");
    SEL container=NSSelectorFromString(@"dataContainerURL");
    if (![proxy respondsToSelector:container]) return nil;
    NSURL *url=((id(*)(id,SEL))objc_msgSend)(proxy,container);
    return [url.path stringByAppendingPathComponent:@"Documents/WAOSVersion/diagnostics.log"];
}
static void notify(NSString *name) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),(__bridge CFStringRef)name,NULL,NULL,YES);
}
@interface WALogController : UIViewController
@end
@implementation WALogController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"Diagnostics Log";
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refresh)];
    UITextView *text=[[UITextView alloc] initWithFrame:self.view.bounds];
    text.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    text.editable=NO; text.font=[UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    text.backgroundColor=UIColor.systemBackgroundColor;
    self.view=text; [self refresh];
}
- (void)refresh {
    NSString *path=logLocation(); NSError *error=nil;
    NSString *contents=path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error] : nil;
    ((UITextView *)self.view).text=contents ?: @"No readable log yet. Turn on Logging, open WhatsApp, then return here and refresh. If Settings cannot read the app container, use Open in Filza.";
}
@end
@interface WAPreferences : PSListController
@end
@interface WADiagnostics : WAPreferences
@end
@implementation WAPreferences
- (NSArray *)specifiers {
    if (!_specifiers) _specifiers=[self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}
- (id)readPreferenceValue:(PSSpecifier *)specifier {
    CFPropertyListRef value=CFPreferencesCopyAppValue((__bridge CFStringRef)[specifier propertyForKey:@"key"],(__bridge CFStringRef)Domain);
    return value ? CFBridgingRelease(value) : [specifier propertyForKey:@"default"];
}
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    CFPreferencesSetAppValue((__bridge CFStringRef)[specifier propertyForKey:@"key"],(__bridge CFPropertyListRef)value,(__bridge CFStringRef)Domain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)Domain);
    notify(@"uk.local.waosversion/preferencesChanged");
}
- (void)showMessage:(NSString *)message {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"WAOSVersion" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)viewLog { [self.navigationController pushViewController:[WALogController new] animated:YES]; }
- (void)runDiagnostics {
    notify(@"uk.local.waosversion/diagnose");
    [self showMessage:@"Requested a diagnostic snapshot. Logging must be on and WhatsApp must be running. Open WhatsApp briefly, then refresh the log. PROBE lines are self-tests; HIT lines show calls observed in WhatsApp's process."];
}
- (void)openFilza {
    NSString *path=logLocation();
    if (!path) { [self showMessage:@"Could not find WhatsApp's data container. Open WhatsApp once and try again."]; return; }
    NSString *encoded=[path stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    NSURL *url=[NSURL URLWithString:[@"filza://view" stringByAppendingString:encoded]];
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL success) {
        if (!success) dispatch_async(dispatch_get_main_queue(), ^{ [self showMessage:@"Could not open Filza. Make sure Filza is installed. You can also use View Log here."]; });
    }];
}
- (void)copyLocation {
    NSString *path=logLocation();
    if (path) { UIPasteboard.generalPasteboard.string=path; [self showMessage:path]; }
    else [self showMessage:@"WhatsApp's data container is unavailable."];
}
@end
@implementation WADiagnostics
- (NSArray *)specifiers {
    if (!_specifiers) _specifiers=[self loadSpecifiersFromPlistName:@"Diagnostics" target:self];
    return _specifiers;
}
@end
