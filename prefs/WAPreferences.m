#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSTableCell.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import "../WASettings.h"
#include <spawn.h>
#include <sys/wait.h>
#include <errno.h>
extern char **environ;
#define WA_DYLIB @"/var/jb/Library/MobileSubstrate/DynamicLibraries/WAOSVersion.dylib"
static BOOL injectionEnabled(void) { return [NSFileManager.defaultManager fileExistsAtPath:WA_DYLIB]; }
static int setInjection(BOOL on) {
    const char *exe="/var/jb/usr/libexec/waosversion-control";
    char *args[]={(char *)exe,(char *)(on?"on":"off"),NULL};
    pid_t pid; int status=0;
    int error=posix_spawn(&pid,exe,NULL,NULL,args,environ);
    if (error) return error;
    pid_t result; do { result=waitpid(pid,&status,0); } while (result<0 && errno==EINTR);
    if (result<0 || !WIFEXITED(status)) return -1;
    return WEXITSTATUS(status);
}

static NSString *appContainer(NSString *identifier) {
    Class cls=NSClassFromString(@"LSApplicationProxy");
    SEL lookup=NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (![cls respondsToSelector:lookup]) return nil;
    id proxy=((id(*)(id,SEL,id))objc_msgSend)(cls,lookup,identifier);
    SEL container=NSSelectorFromString(@"dataContainerURL");
    if (![proxy respondsToSelector:container]) return nil;
    NSURL *url=((id(*)(id,SEL))objc_msgSend)(proxy,container);
    return [url isKindOfClass:NSURL.class] && url.isFileURL ? url.path : nil;
}
static NSString *logLocation(void) {
    return [WADocumentsDirectoryForContainer(appContainer(@"net.whatsapp.WhatsApp")) stringByAppendingPathComponent:@"WAOSVersion/diagnostics.log"];
}
// Copy only our own settings into each installed application's data container.
// Verify the entire dictionary, not just the last switch. Preserve explicit OFFs.
static BOOL syncSettings(NSDictionary *settings) {
    BOOL success=YES;
    NSDictionary *profile=[NSDictionary dictionaryWithContentsOfFile:WA_PROFILE_PATH];
    if (!settings || !profile) return NO;
    NSMutableDictionary *payload=[settings mutableCopy];
    payload[@"WAOSVersionProfile"]=profile;
    for (NSString *identifier in @[@"net.whatsapp.WhatsApp",@"net.whatsapp.WhatsAppSMB"]) {
        NSString *home=appContainer(identifier);
        if (!home.length) {
            if ([identifier isEqual:@"net.whatsapp.WhatsApp"]) success=NO;
            continue;
        }
        NSString *path=WASettingsPathForDocuments(WADocumentsDirectoryForContainer(home));
        NSFileManager *fm=NSFileManager.defaultManager;
        if (![WAReadSettingsAtPath(path,NULL) isEqualToDictionary:payload]) {
            if (![fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil] ||
                ![payload writeToFile:path atomically:YES] ||
                ![WAReadSettingsAtPath(path,NULL) isEqualToDictionary:payload]) {
                // Best effort remove an older copy, so failed sync does not leave old choices active.
                [fm removeItemAtPath:path error:nil];
                success=NO;
            }
        }
    }
    return success;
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
    text.textColor=UIColor.labelColor;
    text.textContainerInset=UIEdgeInsetsMake(16,16,16,16);
    text.alwaysBounceVertical=YES;
    self.view=text; [self refresh];
}
- (void)refresh {
    NSString *path=logLocation(); NSError *error=nil;
    NSString *contents=path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error] : nil;
    ((UITextView *)self.view).text=contents ?: [NSString stringWithFormat:@"No readable log. Injection: %@. Logging setting: %@.\nPath: %@\nRead error: %@\nEnable injection and logging, respring and relaunch WhatsApp. Run Diagnostic Snapshot to check for a response.",injectionEnabled()?@"ON":@"OFF",WASettingBool(WAReadSettings(),@"LoggingEnabled")?@"ON":@"OFF",path?:@"Container unavailable",error.localizedDescription?:@"No file/container"];
}
@end
@interface WAPreferences : PSListController
@property(nonatomic) BOOL waitingForDiagnostic;
@property(nonatomic,strong) UIView *versionHero;
@property(nonatomic,strong) CAGradientLayer *heroGradient;
- (void)showMessage:(NSString *)message;
- (void)diagnosticReply:(NSString *)name;
@end
static void diagnosticReply(CFNotificationCenterRef center,void *observer,CFStringRef name,const void *object,CFDictionaryRef info) {
    WAPreferences *controller=(__bridge WAPreferences *)observer;
    NSString *reply=[(__bridge NSString *)name copy];
    dispatch_async(dispatch_get_main_queue(), ^{ [controller diagnosticReply:reply]; });
}
@interface WAHooks : WAPreferences
@end
@interface WADiagnostics : WAPreferences
@end
@implementation WAPreferences
- (UITableViewStyle)tableViewStyle {
    return UITableViewStyleInsetGrouped;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if ([self class]!=WAPreferences.class) return;
    self.navigationItem.title = @"WAOSVersion";
    UITableView *table = self.table;
    if (!table) return;
    table.backgroundColor = UIColor.systemGroupedBackgroundColor;
    table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(
        0, 0, CGRectGetWidth(table.bounds), 140)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIView *hero = [UIView new];
    hero.frame = CGRectMake(16, 16, MAX(0, CGRectGetWidth(header.bounds) - 32), 110);
    hero.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    hero.layer.cornerRadius = 19;
    hero.layer.masksToBounds = YES;
    [header addSubview:hero];
    self.versionHero = hero;

    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.colors = @[
        (__bridge id)[UIColor colorWithRed:0.11 green:0.17 blue:0.25 alpha:1].CGColor,
        (__bridge id)[UIColor colorWithRed:0.16 green:0.30 blue:0.34 alpha:1].CGColor
    ];
    gradient.startPoint = CGPointMake(0, 0);
    gradient.endPoint = CGPointMake(1, 1);
    gradient.frame = hero.bounds;
    [hero.layer insertSublayer:gradient atIndex:0];
    self.heroGradient = gradient;

    UIView *emblem = [UIView new];
    emblem.translatesAutoresizingMaskIntoConstraints = NO;
    emblem.backgroundColor = UIColor.clearColor;
    emblem.layer.cornerRadius = 15;
    [hero addSubview:emblem];

    UIImageView *phone = [[UIImageView alloc] initWithImage:
                          [UIImage imageNamed:@"icon" inBundle:[NSBundle bundleForClass:WAPreferences.class] compatibleWithTraitCollection:nil] ?: [UIImage systemImageNamed:@"iphone"]];
    phone.translatesAutoresizingMaskIntoConstraints = NO;
    phone.tintColor = UIColor.whiteColor;
    phone.layer.cornerRadius=12;
    phone.clipsToBounds=YES;
    phone.contentMode = UIViewContentModeScaleAspectFit;
    [emblem addSubview:phone];

    UILabel *heading = [UILabel new];
    heading.translatesAutoresizingMaskIntoConstraints = NO;
    heading.text = @"WAOSVersion";
    heading.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    heading.textColor = UIColor.whiteColor;
    heading.adjustsFontSizeToFitWidth = YES;
    heading.minimumScaleFactor = 0.83;
    [hero addSubview:heading];

    UILabel *tagline = [UILabel new];
    tagline.translatesAutoresizingMaskIntoConstraints = NO;
    tagline.text = @"iOS version compatibility";
    tagline.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    tagline.textColor = [UIColor colorWithWhite:1 alpha:0.70];
    [hero addSubview:tagline];

    [NSLayoutConstraint activateConstraints:@[
        [emblem.leadingAnchor constraintEqualToAnchor:hero.leadingAnchor constant:18],
        [emblem.centerYAnchor constraintEqualToAnchor:hero.centerYAnchor],
        [emblem.widthAnchor constraintEqualToConstant:54],
        [emblem.heightAnchor constraintEqualToConstant:54],
        [phone.centerXAnchor constraintEqualToAnchor:emblem.centerXAnchor],
        [phone.centerYAnchor constraintEqualToAnchor:emblem.centerYAnchor],
        [phone.widthAnchor constraintEqualToConstant:27],
        [phone.heightAnchor constraintEqualToConstant:27],
        [heading.leadingAnchor constraintEqualToAnchor:emblem.trailingAnchor constant:15],
        [heading.trailingAnchor constraintLessThanOrEqualToAnchor:hero.trailingAnchor constant:-12],
        [heading.bottomAnchor constraintEqualToAnchor:hero.centerYAnchor constant:-2],
        [tagline.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
        [tagline.topAnchor constraintEqualToAnchor:hero.centerYAnchor constant:6],
        [tagline.trailingAnchor constraintLessThanOrEqualToAnchor:hero.trailingAnchor constant:-12]
    ]];

    table.tableHeaderView = header;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.heroGradient.frame = self.versionHero.bounds;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.view.tintColor=UIColor.systemBlueColor;
    // Migrate existing choices on first opening Settings after an upgrade.
    if (!syncSettings(WAReadSettings())) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self showMessage:@"Could not sync settings to WhatsApp. Open WhatsApp once, then return to Settings. Hooks remain disabled if the app cannot read its copy."]; });
    }
}
- (NSArray *)specifiers {
    if (!_specifiers) _specifiers=[self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}
// Keep native Preferences switch cells and callbacks. Style only presentation.
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[super tableView:tableView cellForRowAtIndexPath:indexPath];
    cell.tintColor=UIColor.systemBlueColor;
    cell.textLabel.adjustsFontSizeToFitWidth=YES;
    cell.textLabel.minimumScaleFactor=0.75;
    NSString *label=cell.textLabel.text;
    if ([label isEqualToString:@"Disable All Hooks"]) {
        cell.textLabel.textColor=UIColor.systemRedColor;
    } else if ([label isEqualToString:@"Enable All Hooks"]) {
        cell.textLabel.textColor=UIColor.systemBlueColor;
    }
    NSString *symbol=nil;
    if ([label isEqualToString:@"Hook Testing"]) symbol=@"slider.horizontal.3";
    else if ([label isEqualToString:@"Diagnostics"]) symbol=@"waveform.path.ecg";
    if (symbol) {
        UIImageSymbolConfiguration *configuration=[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightSemibold];
        cell.imageView.image=[UIImage systemImageNamed:symbol withConfiguration:configuration];
        cell.imageView.tintColor=UIColor.systemBlueColor;
    }
    return cell;
}
- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key=[specifier propertyForKey:@"key"];
    if ([key isEqual:@"Enabled"]) return @(injectionEnabled());
    if ([WAHookKeys() containsObject:key]) return @(WAHookEnabled(WAReadSettings(),key));
    if ([key isEqual:@"DeviceSpecificVersion"]) return @(WADeviceMatchingEnabled(WAReadSettings()));
    return @(WASettingBool(WAReadSettings(),key));
}
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key=[specifier propertyForKey:@"key"];
    if ([key isEqual:@"Enabled"]) {
        if ([value boolValue] && !syncSettings(WAReadSettings())) {
            [self reloadSpecifiers];
            [self showMessage:@"Could not sync app settings. Injection was not enabled."];
            return;
        }
        int result=setInjection([value boolValue]);
        [self reloadSpecifiers];
        if (result || injectionEnabled()!=[value boolValue]) {
            [self showMessage:[NSString stringWithFormat:@"Injection change failed (code %d). The switch shows the actual dylib state.",result]];
        } else {
            [self showMessage:@"Injection file changed. Respring, then fully close and reopen WhatsApp. An already running process keeps its loaded code until it exits."];
        }
        return;
    }
    NSMutableDictionary *settings=[WAReadSettings() mutableCopy] ?: [NSMutableDictionary dictionary];
    settings[key]=@([value boolValue]);
    BOOL written=[settings writeToFile:WA_SETTINGS_PATH atomically:YES];
    NSDictionary *saved=WAReadSettings();
    BOOL verified=written && [saved isEqualToDictionary:settings] && syncSettings(saved);
    if (!verified) {
        [self reloadSpecifiers];
        [self showMessage:@"The setting could not be saved or synced to WhatsApp. Reopen this page to retry, then relaunch WhatsApp."];
        return;
    }
    if ([key isEqual:@"LoggingEnabled"]) notify([value boolValue]?@"uk.local.waosversion/loggingOn":@"uk.local.waosversion/loggingOffRequest");
    else notify(@"uk.local.waosversion/preferencesChanged");
    if ([key isEqual:@"LoggingEnabled"] && [value boolValue] && !injectionEnabled()) [self showMessage:@"Logging is selected, but injection is OFF. Turn Enabled ON, respring and relaunch WhatsApp to create a log. OFF intentionally loads no diagnostic code."];
}
- (void)setAllHooks:(BOOL)on {
    NSMutableDictionary *settings=[WAReadSettings() mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSString *key in WAHookKeys()) settings[key]=@(on);
    BOOL success=[settings writeToFile:WA_SETTINGS_PATH atomically:YES];
    NSDictionary *saved=WAReadSettings();
    for (NSString *key in WAHookKeys()) if (WAHookEnabled(saved,key)!=on) success=NO;
    success=success && [saved isEqualToDictionary:settings] && syncSettings(saved);
    [self reloadSpecifiers];
    [self showMessage:success?@"Saved. Fully close and reopen WhatsApp before testing.":@"Could not save all hook settings. Check the switches before testing."];
}
- (void)allHooksOff { [self setAllHooks:NO]; }
- (void)allHooksOn { [self setAllHooks:YES]; }
- (void)showMessage:(NSString *)message {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"WAOSVersion" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)viewLog { [self.navigationController pushViewController:[WALogController new] animated:YES]; }
- (void)dealloc {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),(__bridge void *)self);
}
- (void)diagnosticReply:(NSString *)name {
    if (!self.waitingForDiagnostic) return;
    self.waitingForDiagnostic=NO;
    NSString *message=[name hasSuffix:@"/logWritten"] ? @"WhatsApp responded and wrote the log. Tap View Log." :
        ([name hasSuffix:@"/loggingOff"] ? @"WhatsApp responded, but sees Logging OFF. Close and reopen WhatsApp after enabling Logging." :
        @"WhatsApp responded, but could not write its log. Check the app container permissions and free storage.");
    [self showMessage:message];
}
- (void)runDiagnostics {
    if (!injectionEnabled()) { [self showMessage:@"Injection is OFF. No tweak or logger will load in a fresh WhatsApp process. Enable it, respring and relaunch WhatsApp first."]; return; }
    if (!WASettingBool(WAReadSettings(),@"LoggingEnabled")) { [self showMessage:@"Turn Logging ON first."]; return; }
    if (!syncSettings(WAReadSettings())) { [self showMessage:@"Settings sync failed. Check the application container and configuration file."]; return; }
    CFNotificationCenterRef center=CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterRemoveEveryObserver(center,(__bridge void *)self);
    for (NSString *name in @[@"uk.local.waosversion/logWritten",@"uk.local.waosversion/logFailed",@"uk.local.waosversion/loggingOff"])
        CFNotificationCenterAddObserver(center,(__bridge void *)self,diagnosticReply,(__bridge CFStringRef)name,NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
    self.waitingForDiagnostic=YES;
    notify(@"uk.local.waosversion/diagnose");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC),dispatch_get_main_queue(), ^{
        if (!self.waitingForDiagnostic) return;
        self.waitingForDiagnostic=NO;
        [self showMessage:@"No response from WhatsApp. Open it, reproduce the warning, then return here. A suspended app, blocked injection or startup failure can cause no response; this does not confirm which."];
    });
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

@implementation WAHooks
- (NSArray *)specifiers {
    if (!_specifiers) _specifiers=[self loadSpecifiersFromPlistName:@"Hooks" target:self];
    return _specifiers;
}
@end
