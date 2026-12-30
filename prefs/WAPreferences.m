#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSTableCell.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import "../WASettings.h"
#include <spawn.h>
#include <sys/sysctl.h>
#include <string.h>
#include <sys/wait.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
extern char **environ;
#define WA_DYLIB @"/var/jb/Library/MobileSubstrate/DynamicLibraries/WAOSVersion.dylib"
static NSString *const WARelaunchNote=@"Fully close and reopen WhatsApp to apply changes.";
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

static NSString *appContainer(NSString *identifier, BOOL *installed) {
    Class cls=NSClassFromString(@"LSApplicationProxy");
    SEL lookup=NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (![cls respondsToSelector:lookup]) return nil;
    id proxy=((id(*)(id,SEL,id))objc_msgSend)(cls,lookup,identifier);
    SEL installedSelector=NSSelectorFromString(@"isInstalled");
    if (installed && [proxy respondsToSelector:installedSelector])
        *installed=((BOOL(*)(id,SEL))objc_msgSend)(proxy,installedSelector);
    SEL container=NSSelectorFromString(@"dataContainerURL");
    if (![proxy respondsToSelector:container]) return nil;
    NSURL *url=((id(*)(id,SEL))objc_msgSend)(proxy,container);
    return [url isKindOfClass:NSURL.class] && url.isFileURL ? url.path : nil;
}
// Upgrade housekeeping only. Open directory components without following symlinks;
// unlink exact retired files, never a directory tree or WhatsApp's own data.
static BOOL removeRetiredFiles(NSString *home) {
    int root=open(home.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_NOFOLLOW);
    if (root<0) return NO;
    BOOL success=YES;
    const char *parents[]={"Documents","Library"};
    for (int i=0;i<2;i++) {
        int parent=openat(root,parents[i],O_RDONLY|O_DIRECTORY|O_NOFOLLOW);
        if (parent<0) { if (errno!=ENOENT) success=NO; continue; }
        if (i==1) {
            int caches=openat(parent,"Caches",O_RDONLY|O_DIRECTORY|O_NOFOLLOW);
            int savedError=errno;
            close(parent);
            parent=caches;
            if (parent<0) { if (savedError!=ENOENT) success=NO; continue; }
        }
        int dir=openat(parent,"WAOSVersion",O_RDONLY|O_DIRECTORY|O_NOFOLLOW);
        if (dir<0) { if (errno!=ENOENT) success=NO; }
        else {
            if (i==0) {
                if (unlinkat(dir,"diagnostics.log",0)<0 && errno!=ENOENT) success=NO;
                if (unlinkat(dir,"diagnostics.log.previous",0)<0 && errno!=ENOENT) success=NO;
            } else {
                if (unlinkat(dir,"SystemVersion.plist",0)<0 && errno!=ENOENT) success=NO;
            }
            close(dir);
        }
        // Remove the old cache directory only if empty; keep Documents/settings.plist.
        if (i==1 && dir>=0) unlinkat(parent,"WAOSVersion",AT_REMOVEDIR);
        close(parent);
    }
    close(root);
    return success;
}
static BOOL cleanRetiredData(void) {
    BOOL success=YES;
    // Earlier releases stored their options in this now-unused CFPreferences domain.
    CFStringRef domain=CFSTR("uk.local.waosversion");
    CFArrayRef keys=CFPreferencesCopyKeyList(domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
    if (keys) {
        for (CFIndex i=0;i<CFArrayGetCount(keys);i++)
            CFPreferencesSetValue((CFStringRef)CFArrayGetValueAtIndex(keys,i),NULL,domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
        CFRelease(keys);
        if (!CFPreferencesSynchronize(domain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost)) success=NO;
    }
    for (NSString *identifier in @[@"net.whatsapp.WhatsApp",@"net.whatsapp.WhatsAppSMB"]) {
        NSString *home=appContainer(identifier,NULL);
        if (home.length && !removeRetiredFiles(home)) success=NO;
    }
    return success;
}
// Copy only our own settings into each installed application's data container.
// Verify the entire dictionary, not just the last switch. Preserve explicit OFFs.
static BOOL syncSettings(NSDictionary *settings) {
    BOOL success=YES;
    NSDictionary *profile=[NSDictionary dictionaryWithContentsOfFile:WA_PROFILE_PATH];
    if (!settings || !profile) return NO;
    NSDictionary *active=WAActiveSettings(settings);
    if (![active isEqualToDictionary:settings]) {
        if (![active writeToFile:WA_SETTINGS_PATH atomically:YES] ||
            ![WAReadSettings() isEqualToDictionary:active]) return NO;
    }
    NSMutableDictionary *payload=[active mutableCopy];
    payload[@"WAOSVersionProfile"]=profile;
    BOOL foundContainer=NO;
    for (NSString *identifier in @[@"net.whatsapp.WhatsApp",@"net.whatsapp.WhatsAppSMB"]) {
        BOOL installed=NO;
        NSString *home=appContainer(identifier,&installed);
        if (!home.length) {
            if (installed) success=NO;
            continue;
        }
        foundContainer=YES;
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
    return foundContainer && success;
}
static NSDictionary *WAReadLocalStatus(NSString *home) {
    NSString *path=WAStatusPathForDocuments(WADocumentsDirectoryForContainer(home));
    if (!path.length) return nil;
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    if (fd<0) return nil;
    struct stat st;
    if (fstat(fd,&st)!=0 || !S_ISREG(st.st_mode) || st.st_size<=0 || st.st_size>8192) { close(fd); return nil; }
    unsigned char bytes[8192]; size_t total=0, length=(size_t)st.st_size;
    while (total<length) {
        ssize_t n=read(fd,bytes+total,length-total);
        if (n<0 && errno==EINTR) continue;
        if (n<=0) { close(fd); return nil; }
        total+=(size_t)n;
    }
    close(fd);
    NSData *data=[NSData dataWithBytes:bytes length:total];
    id value=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:nil];
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
static NSString *WAStatusResultsText(void) {
    NSDictionary *settings=WAReadSettings();
    if (!settings) return @"Settings are unreadable. Reopen WAOSVersion to retry.";
    if (!WASettingBool(settings,@"StatusDiagnostics")) return @"Diagnostics are off. Enable them, fully close and reopen WhatsApp, then return here.";
    if (!injectionEnabled()) return @"The master switch is off. Enable the tweak and relaunch WhatsApp to collect results.";
    BOOL active=NO;
    for (NSString *key in WAHookKeys()) if (WAHookEnabled(settings,key)) { active=YES; break; }
    if (!active || !WAHasHookConfiguration(settings)) return @"No active hooks. No status report will be collected.";
    NSArray *states=@[@"Not installed",@"Off",@"Class missing",@"Property mismatch",@"Setter mismatch",@"Getter mismatch",@"Installed",@"Rebinding registered (call not yet confirmed)",@"Unavailable"];
    NSArray *profiles=@[@"Not checked",@"Valid",@"No matching device firmware",@"Missing or invalid firmware",@"No reporting hooks enabled"];
    NSArray *primaryKeys=WAPrimaryHookKeys();
    NSArray *primaryNames=@[@"App Payload Version",@"App Payload Build",@"System Version Numbers",@"Named OS Build",@"iOS Support Version",@"Named Product Version",@"Internal Version Import",@"Internal Version",@"Device Version",@"HTTP User-Agent iOS",@"Startup App Build Expiry",@"Main Screen App Build Expiry",@"Startup Server Build Expiry",@"Delegate Server Build Expiry",@"Saved Server Expiry Date",@"WhatsApp Build Expiry Date",@"Delegate Expiry Check",@"Main Screen Expiry Action",@"Hide iOS Update Banner",@"Hide Build Expiry Reminders",@"Hide iOS Update Alert",@"Platform Deprecation Import",@"Platform Deprecation",@"Deadline Enforcement Import",@"Deadline Enforcement",@"Deprecation Deadline Import",@"Deprecation Deadline",@"Deprecation Warnings Import",@"Deprecation Warnings",@"Meta OS Version",@"OS Version Formatter",@"FOA Logged Out",@"FOA Properties",@"Fix Legacy Camera",@"Expiry Screens",@"Numeric OS Query",@"System Version File",@"System Version URL",@"System File Reader",@"System Stream Reader",@"Kernel Version",@"Update Banner Properties"];
    NSArray *expiryStates=@[@"Not checked",@"Class missing",@"Method missing",@"Signature mismatch",@"Installation verified at startup",@"Installation not verified",@"Unavailable",@"Installation requested (not verified)"];
    NSMutableString *output=[NSMutableString string];
    NSArray *identifiers=@[@"net.whatsapp.WhatsApp",@"net.whatsapp.WhatsAppSMB"];
    for (NSUInteger app=0;app<identifiers.count;app++) {
        NSString *home=appContainer(identifiers[app],NULL);
        if (!home.length) continue;
        if (output.length) [output appendString:@"\n\n"];
        [output appendFormat:@"%@\n",app==0?@"WHATSAPP":@"WHATSAPP BUSINESS"];
        if (app==1 && !WASettingBool(settings,@"IncludeBusiness")) {
            [output appendString:@"WhatsApp Business support is off."];
            continue;
        }
        NSDictionary *report=WAReadLocalStatus(home);
        id rawStates=report[@"states"], rawCalls=report[@"calls"], rawProfile=report[@"profile"];
        NSDate *date=[report[@"captured"] isKindOfClass:NSDate.class] ? report[@"captured"] : nil;
        if (![report[@"schema"] isEqual:@1] || ![report[@"generation"] isEqual:WAStatusGeneration(settings)] ||
            ![rawStates isKindOfClass:NSArray.class] || [rawStates count]!=4 ||
            ![rawCalls isKindOfClass:NSArray.class] || [rawCalls count]!=4 ||
            ![rawProfile isKindOfClass:NSNumber.class] || !date) {
            [output appendString:@"No current results. Fully close and reopen this app, then return here."];
            continue;
        }
        NSUInteger profile=[rawProfile unsignedIntegerValue];
        id appVersion=report[@"appVersion"];
        if ([appVersion isKindOfClass:NSString.class] && [appVersion length]<=64)
            [output appendFormat:@"App version: %@\n",appVersion];
        [output appendFormat:@"Last captured: %@\nFirmware profile: %@\n",
            [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterMediumStyle],
            profile<profiles.count?profiles[profile]:@"Unknown"];
        [output appendString:@"\nCORE HOOKS\n"];
        for (NSUInteger i=0;i<[rawStates count];i++) {
            id state=rawStates[i], called=rawCalls[i];
            NSUInteger index=[state isKindOfClass:NSNumber.class] ? [state unsignedIntegerValue] : states.count;
            BOOL seen=[called isKindOfClass:NSNumber.class] && [called boolValue];
            NSString *status=index<states.count?states[index]:@"Unknown";
            if (index==7 && seen) status=@"Rebinding called";
            [output appendFormat:@"\n%@\n%@ · Called: %@\n",primaryNames[i],status,seen?@"Yes":@"No"];
        }
        id primary=report[@"primary"], expiry=report[@"expiryInstall"];
        if ([primary isKindOfClass:NSDictionary.class] && [expiry isKindOfClass:NSDictionary.class] && primaryKeys.count==primaryNames.count) {
            NSArray *sections=@[@"ADDITIONAL iOS REPORTING",@"FULL-SCREEN UPDATE POPUP",@"IN-APP UPDATE WARNINGS",@"iOS DEPRECATION CHECKS",@"REPORTING & COMPATIBILITY",@"LOCAL SYSTEM READS"];
            for (NSUInteger i=[rawStates count];i<primaryKeys.count;i++) {
                if (i==4 || i==10 || i==18 || i==21 || i==29 || i==35) {
                    NSUInteger section=i==4?0:i==10?1:i==18?2:i==21?3:i==29?4:5;
                    [output appendFormat:@"\n%@\n",sections[section]];
                }
                NSString *key=primaryKeys[i];
                id configured=primary[key], state=expiry[key];
                id observed=report[@"optionalCalls"];
                id called=[observed isKindOfClass:NSDictionary.class] ? observed[key] : nil;
                NSString *summary=@"Unknown";
                if ([configured isKindOfClass:NSNumber.class]) {
                    if (![configured boolValue]) summary=@"Off";
                    else if ([called isKindOfClass:NSNumber.class])
                        summary=[called boolValue] ? @"Called" : @"Enabled · No call observed";
                    else if ([state isKindOfClass:NSNumber.class] && [state unsignedIntegerValue]<expiryStates.count)
                        summary=expiryStates[[state unsignedIntegerValue]];
                    else summary=@"Enabled (installation not measured)";
                }
                [output appendFormat:@"\n%@\n%@\n",primaryNames[i],summary];
            }
        } else [output appendString:@"\nRelaunch WhatsApp to generate the expanded report.\n"];
    }
    if (!output.length) return @"No WhatsApp app container found. Open WhatsApp once and return to WAOSVersion.";
    [output appendString:@"\n\nA call confirms local activity only, not server acceptance. Payload calls count non-empty strings replaced by setters. Only “Called” confirms execution for additional hooks."];
    return output;
}
static NSString *WAHardwareModel(void) {
    char value[64]={0}; size_t len=sizeof(value);
    if (sysctlbyname("hw.machine",value,&len,NULL,0)!=0 || !len || len>sizeof(value) || !memchr(value,0,len)) return nil;
    return [NSString stringWithUTF8String:value];
}
static NSDictionary *WABundledFirmware(void) {
    return [NSDictionary dictionaryWithContentsOfFile:WA_PROFILE_PATH];
}
@interface WAPreferences : PSListController
@property(nonatomic) BOOL checkingFirmware;
- (void)editFirmware;
- (void)checkLatestFirmware;
- (void)resetFirmware;
- (void)saveManualFirmware:(NSDictionary *)pair;
@property(nonatomic,strong) UIView *versionHero;
@property(nonatomic,strong) UILabel *relaunchNote;
@property(nonatomic,strong) CAGradientLayer *heroGradient;
- (void)showMessage:(NSString *)message;
@end
@interface WALocalHooks : WAPreferences
@end
@interface WAHooks : WAPreferences
@end
@interface WAStatusPage : WAPreferences
@end
@implementation WAPreferences
- (UITableViewStyle)tableViewStyle {
    return UITableViewStyleInsetGrouped;
}

- (NSArray *)pageHookKeys {
    if ([self isKindOfClass:WALocalHooks.class]) return WALocalKeys();
    if ([self isKindOfClass:WAHooks.class]) return WAApplicationKeys();
    return @[];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    BOOL main=[self class]==WAPreferences.class;
    BOOL statusPage=[self class]==WAStatusPage.class;
    NSString *hookTitle=[self isKindOfClass:WALocalHooks.class] ? @"Local Hooks" : @"Application Hooks";
    self.navigationItem.title = main ? @"WAOSVersion" : (statusPage ? @"Diagnostics" : hookTitle);
    UITableView *table = self.table;
    if (!table) return;
    table.backgroundColor = UIColor.systemGroupedBackgroundColor;
    table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(
        0, 0, MAX(280,CGRectGetWidth(table.bounds)), 145)];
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
    emblem.backgroundColor = main ? UIColor.clearColor : [UIColor colorWithRed:0.17 green:0.75 blue:0.46 alpha:1];
    emblem.layer.cornerRadius = 15;
    [hero addSubview:emblem];

    UIImageView *phone = [[UIImageView alloc] initWithImage:
                          (main ? ([UIImage imageNamed:@"icon" inBundle:[NSBundle bundleForClass:WAPreferences.class] compatibleWithTraitCollection:nil] ?: [UIImage systemImageNamed:@"iphone"]) : [UIImage systemImageNamed:statusPage ? @"stethoscope" : @"slider.horizontal.3"])];
    phone.translatesAutoresizingMaskIntoConstraints = NO;
    phone.tintColor = UIColor.whiteColor;
    phone.layer.cornerRadius=12;
    phone.clipsToBounds=YES;
    phone.contentMode = UIViewContentModeScaleAspectFit;
    [emblem addSubview:phone];

    UILabel *heading = [UILabel new];
    heading.translatesAutoresizingMaskIntoConstraints = NO;
    heading.text = @"WAOSVersion";
    if (!main) heading.text=statusPage ? @"Diagnostics" : hookTitle;
    heading.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    heading.textColor = UIColor.whiteColor;
    heading.adjustsFontSizeToFitWidth = YES;
    heading.minimumScaleFactor = 0.83;
    [hero addSubview:heading];

    UILabel *tagline = [UILabel new];
    tagline.translatesAutoresizingMaskIntoConstraints = NO;
    tagline.text = main ? @"iOS spoofing for WhatsApp" : (statusPage ? @"On-device hook status" : [NSString stringWithFormat:@"%lu configurable controls",(unsigned long)[self pageHookKeys].count]);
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
        [phone.widthAnchor constraintEqualToConstant:main?54:27],
        [phone.heightAnchor constraintEqualToConstant:main?54:27],
        [heading.leadingAnchor constraintEqualToAnchor:emblem.trailingAnchor constant:15],
        [heading.trailingAnchor constraintLessThanOrEqualToAnchor:hero.trailingAnchor constant:-12],
        [heading.bottomAnchor constraintEqualToAnchor:hero.centerYAnchor constant:-2],
        [tagline.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
        [tagline.topAnchor constraintEqualToAnchor:hero.centerYAnchor constant:6],
        [tagline.trailingAnchor constraintLessThanOrEqualToAnchor:hero.trailingAnchor constant:-12]
    ]];

    if (!main && !statusPage) {
        UILabel *note=[UILabel new];
        note.text=WARelaunchNote;
        note.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        note.textColor=UIColor.secondaryLabelColor;
        note.numberOfLines=0;
        note.adjustsFontForContentSizeCategory=YES;
        self.relaunchNote=note;
        [header addSubview:note];
    }
    table.tableHeaderView = header;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UITableView *table=self.table;
    UIView *header=table.tableHeaderView;
    UILabel *note=self.relaunchNote;
    CGFloat width=CGRectGetWidth(table.bounds);
    // Preferences can load a page before its table has a usable width.
    // Measure again after rotation, split-view resizing and Dynamic Type changes.
    if (note && header && note.superview==header && width>=200) {
        CGFloat textWidth=width-48;
        CGFloat height=ceil([note sizeThatFits:CGSizeMake(textWidth,CGFLOAT_MAX)].height);
        CGFloat top=CGRectGetMaxY(self.versionHero.frame)+10;
        CGSize size=CGSizeMake(width,top+height+4);
        BOOL changed=!CGSizeEqualToSize(header.frame.size,size);
        if (changed) {
            CGRect frame=header.frame;
            frame.size=size;
            header.frame=frame;
        }
        note.frame=CGRectMake(24,top,textWidth,height);
        if (changed) table.tableHeaderView=header;
    }
    self.heroGradient.frame = self.versionHero.bounds;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.view.tintColor=UIColor.systemBlueColor;
    [self reloadSpecifiers];
    // Migrate existing choices and remove retired files after upgrading.
    BOOL cleaned=cleanRetiredData();
    if (!syncSettings(WAReadSettings())) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self showMessage:@"Could not sync settings to WhatsApp. Open WhatsApp once, then return to Settings. Hooks remain disabled if the app cannot read its copy."]; });
    } else if (!cleaned) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self showMessage:@"Some files from an older WAOSVersion installation could not be removed. Reopen Settings to retry."]; });
    }
}
- (NSArray *)specifiers {
    if (!_specifiers) _specifiers=[self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}
// Native cells retain the actual switch targets, selectors and accessibility.
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[super tableView:tableView cellForRowAtIndexPath:indexPath];
    PSSpecifier *specifier=[self specifierAtIndexPath:indexPath];
    NSString *identifier=[specifier propertyForKey:@"id"];
    NSString *label=[specifier propertyForKey:@"label"] ?: specifier.name;
    NSString *subtitle=[specifier propertyForKey:@"waSubtitle"];
    NSString *description=[specifier propertyForKey:@"waDescription"];
    NSString *warning=[specifier propertyForKey:@"waWarning"];
    UILabel *title=[cell isKindOfClass:PSTableCell.class] ? ((PSTableCell *)cell).titleLabel : cell.textLabel;
    cell.tintColor=UIColor.systemBlueColor;
    title.adjustsFontSizeToFitWidth=YES;
    title.minimumScaleFactor=0.65;
    if ([identifier isEqual:@"editFirmware"]) {
        NSDictionary *pair=WAManualFirmware(WAReadSettings(),WABundledFirmware());
        subtitle=pair ? [NSString stringWithFormat:@"Manual target: iOS %@ · %@",pair[@"ProductVersion"],pair[@"ProductBuildVersion"]] : @"No valid manual target";
        UILabel *edit=[[UILabel alloc] initWithFrame:CGRectZero];
        edit.text=@"Edit ›";
        edit.textColor=UIColor.systemBlueColor;
        edit.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        [edit sizeToFit];
        edit.userInteractionEnabled=NO;
        edit.isAccessibilityElement=NO;
        cell.accessoryView=edit;
        cell.accessibilityHint=@"Opens the editor for the target iOS version and build.";
        cell.selectionStyle=UITableViewCellSelectionStyleDefault;
    }
    if (subtitle.length && title) {
        title.numberOfLines=warning.length ? 6 : (description.length ? 5 : 2);
        title.lineBreakMode=(description.length||warning.length) ? NSLineBreakByWordWrapping : NSLineBreakByTruncatingTail;
        if (description.length||warning.length) title.adjustsFontSizeToFitWidth=NO;
        NSMutableAttributedString *display=[[NSMutableAttributedString alloc] initWithString:label ?: @"" attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:16 weight:UIFontWeightMedium],NSForegroundColorAttributeName:UIColor.labelColor}];
        if (warning.length) {
            [display appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n" stringByAppendingString:warning] attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:12 weight:UIFontWeightBold],NSForegroundColorAttributeName:UIColor.systemOrangeColor}]];
        }
        if (description.length) {
            [display appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n" stringByAppendingString:description] attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:12 weight:UIFontWeightRegular],NSForegroundColorAttributeName:UIColor.secondaryLabelColor}]];
        }
        [display appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n" stringByAppendingString:subtitle] attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:10 weight:UIFontWeightRegular],NSForegroundColorAttributeName:UIColor.tertiaryLabelColor}]];
        title.attributedText=display;
        cell.accessibilityLabel=[[NSString stringWithFormat:@"%@%@%@",label,warning.length?[@", " stringByAppendingString:warning]:@"",description.length?[@", " stringByAppendingString:description]:@""] stringByAppendingFormat:@", %@",subtitle];
    }
    if ([identifier isEqual:@"allHooksOff"]) title.textColor=UIColor.systemRedColor;
    else if ([identifier isEqual:@"allHooksOn"]) title.textColor=UIColor.systemBlueColor;
    NSString *symbol=[specifier propertyForKey:@"waIcon"];
    if (symbol) {
        UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIFontWeightSemibold];
        cell.imageView.image=[UIImage systemImageNamed:symbol withConfiguration:cfg];
        cell.imageView.tintColor=[identifier isEqual:@"allHooksOff"] ? UIColor.systemRedColor : UIColor.systemBlueColor;
    }
    return cell;
}
- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key=[specifier propertyForKey:@"key"];
    if ([key isEqual:@"Enabled"]) return @(injectionEnabled());
    if ([key isEqual:@"LocalEnabled"] || [key isEqual:@"ApplicationEnabled"])
        return @(WASectionEnabled(WAReadSettings(),key));
    if ([WAHookKeys() containsObject:key]) return @(WAHookSelected(WAReadSettings(),key));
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
    NSMutableDictionary *settings=[WAReadSettings() mutableCopy];
    if (!settings) { [self reloadSpecifiers]; [self showMessage:@"Settings are unreadable. Your choices could not be saved."]; return; }
    settings[key]=@([value boolValue]);
    settings[@"StatusGeneration"]=NSUUID.UUID.UUIDString;
    BOOL written=[settings writeToFile:WA_SETTINGS_PATH atomically:YES];
    NSDictionary *saved=WAReadSettings();
    BOOL verified=written && [saved isEqualToDictionary:settings] && syncSettings(saved);
    if (!verified) {
        [self reloadSpecifiers];
        [self showMessage:@"The setting could not be saved or synced to WhatsApp. Reopen this page to retry, then relaunch WhatsApp."];
        return;
    }
    if ([key isEqual:@"LocalEnabled"] || [key isEqual:@"ApplicationEnabled"]) {
        [self showMessage:WARelaunchNote];
        return;
    }
    if ([key isEqual:@"ExtensionsEnabled"]) {
        [self showMessage:@"Extension spoofing changed. Open WhatsApp once so it can apply the change, then its background extensions will follow."];
        return;
    }
    if ([key isEqual:@"DeviceSpecificVersion"]) [self reloadSpecifiers];
    if ([key isEqual:@"StatusDiagnostics"] && [value boolValue]) [self showMessage:@"Diagnostics enabled. Fully close and reopen WhatsApp, then return to this page."];
}
- (void)saveManualFirmware:(NSDictionary *)pair {
    if (pair && !WAFirmwarePairValid(pair)) { [self showMessage:@"Enter a valid iOS version and matching build number."]; return; }
    NSMutableDictionary *settings=[WAReadSettings() mutableCopy];
    if (!settings) { [self showMessage:@"Settings are unreadable."]; return; }
    if (pair) settings[@"ManualFirmware"]=pair;
    else [settings removeObjectForKey:@"ManualFirmware"];
    settings[@"DeviceSpecificVersion"]=@NO;
    settings[@"StatusGeneration"]=NSUUID.UUID.UUIDString;
    BOOL written=[settings writeToFile:WA_SETTINGS_PATH atomically:YES];
    NSDictionary *saved=WAReadSettings();
    BOOL verified=written && [saved isEqualToDictionary:settings] && syncSettings(saved);
    [self reloadSpecifiers];
    [self showMessage:verified ? @"Saved. Fully close and reopen WhatsApp." : @"Could not save or sync firmware settings."];
}
- (void)editFirmware {
    NSDictionary *pair=WAManualFirmware(WAReadSettings(),WABundledFirmware());
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Target Firmware" message:@"Enter an iOS version and its matching build number. Saving switches to manual mode." preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder=@"iOS version"; field.text=pair[@"ProductVersion"]; field.keyboardType=UIKeyboardTypeNumbersAndPunctuation;
        field.autocorrectionType=UITextAutocorrectionTypeNo; field.clearButtonMode=UITextFieldViewModeWhileEditing;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder=@"Build number"; field.text=pair[@"ProductBuildVersion"]; field.autocapitalizationType=UITextAutocapitalizationTypeAllCharacters;
        field.autocorrectionType=UITextAutocorrectionTypeNo; field.clearButtonMode=UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert=alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSArray<UITextField *> *fields=weakAlert.textFields;
        NSString *v=[fields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        NSString *b=[fields[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{ [self saveManualFirmware:@{@"ProductVersion":v,@"ProductBuildVersion":b}]; });
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)resetFirmware {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Restore Default Target?" message:@"Use the version and build bundled with this tweak. Your installed iOS will not change." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Restore" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { dispatch_async(dispatch_get_main_queue(), ^{ [self saveManualFirmware:nil]; }); }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)checkLatestFirmware {
    if (self.checkingFirmware) return;
    NSString *model=WAHardwareModel();
    if (![model isKindOfClass:NSString.class] || [model rangeOfString:@"^iPhone[0-9]+,[0-9]+$" options:NSRegularExpressionSearch].location==NSNotFound) { [self showMessage:@"Could not identify an iPhone model."]; return; }
    self.checkingFirmware=YES;
    NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"https://api.ipsw.me/v4/device/%@?type=ipsw",model]];
    NSURLSessionConfiguration *cfg=NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.timeoutIntervalForRequest=12; cfg.timeoutIntervalForResource=20;
    NSURLSession *session=[NSURLSession sessionWithConfiguration:cfg];
    [[session dataTaskWithURL:url completionHandler:^(NSData *data,NSURLResponse *response,NSError *error) {
        NSDictionary *pair=nil;
        if (!error && [response isKindOfClass:NSHTTPURLResponse.class] && [(NSHTTPURLResponse *)response statusCode]==200 && data.length>0 && data.length<2*1024*1024) {
            id json=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            pair=WALatestSignedFirmware(json,model);
        }
        [session finishTasksAndInvalidate];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.checkingFirmware=NO;
            if (!pair) { [self showMessage:@"Could not find a signed release. Your current firmware settings have not changed."]; return; }
            NSString *message=[NSString stringWithFormat:@"iOS %@ (%@) for %@. Apply this version to the tweak only? This does not update your installed iOS.",pair[@"ProductVersion"],pair[@"ProductBuildVersion"],model];
            UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Latest Signed Firmware" message:message preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
            [alert addAction:[UIAlertAction actionWithTitle:@"Apply" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { dispatch_async(dispatch_get_main_queue(), ^{ [self saveManualFirmware:pair]; }); }]];
            [self presentViewController:alert animated:YES completion:nil];
        });
    }] resume];
}
- (void)setAllHooks:(BOOL)on {
    NSMutableDictionary *settings=[WAReadSettings() mutableCopy];
    if (!settings) { [self reloadSpecifiers]; [self showMessage:@"Settings are unreadable. Your choices could not be saved."]; return; }
    for (NSString *key in [self pageHookKeys]) settings[key]=@(on);
    settings[@"StatusGeneration"]=NSUUID.UUID.UUIDString;
    BOOL success=[settings writeToFile:WA_SETTINGS_PATH atomically:YES];
    NSDictionary *saved=WAReadSettings();
    for (NSString *key in [self pageHookKeys]) if (WAHookSelected(saved,key)!=on) success=NO;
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
@end

@implementation WALocalHooks
- (NSArray *)specifiers {
    if (!_specifiers) _specifiers=[self loadSpecifiersFromPlistName:@"LocalHooks" target:self];
    return _specifiers;
}
@end

@implementation WAHooks
- (NSArray *)specifiers {
    if (!_specifiers) _specifiers=[self loadSpecifiersFromPlistName:@"Hooks" target:self];
    return _specifiers;
}
@end

@implementation WAStatusPage
- (NSArray *)specifiers {
    if (!_specifiers) _specifiers=[self loadSpecifiersFromPlistName:@"Status" target:self];
    return _specifiers;
}
- (void)viewStatusResults {
    UIViewController *controller=[UIViewController new];
    controller.title=@"Diagnostic Results";
    controller.view.backgroundColor=UIColor.systemBackgroundColor;
    UITextView *view=[UITextView new];
    view.translatesAutoresizingMaskIntoConstraints=NO;
    view.editable=NO;
    view.selectable=YES;
    view.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    view.adjustsFontForContentSizeCategory=YES;
    view.textColor=UIColor.labelColor;
    view.backgroundColor=UIColor.systemBackgroundColor;
    view.textContainerInset=UIEdgeInsetsMake(16,16,16,16);
    view.text=WAStatusResultsText();
    [controller.view addSubview:view];
    UILayoutGuide *guide=controller.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [view.topAnchor constraintEqualToAnchor:guide.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor],
        [view.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor]
    ]];
    [self.navigationController pushViewController:controller animated:YES];
}
- (void)copyStatusResults {
    UIPasteboard.generalPasteboard.string=WAStatusResultsText();
    [self showMessage:@"Diagnostic results copied."];
}
- (void)clearStatusResults {
    NSMutableDictionary *settings=[WAReadSettings() mutableCopy];
    if (!settings) { [self showMessage:@"Settings are unreadable. Results could not be cleared."]; return; }
    settings[@"StatusGeneration"]=NSUUID.UUID.UUIDString;
    BOOL saved=[settings writeToFile:WA_SETTINGS_PATH atomically:YES] &&
        [WAReadSettings() isEqualToDictionary:settings] && syncSettings(settings);
    if (!saved) { [self showMessage:@"Could not sync the new diagnostic session. Reopen Settings to retry."]; return; }
    BOOL removed=YES;
    for (NSString *identifier in @[@"net.whatsapp.WhatsApp",@"net.whatsapp.WhatsAppSMB"]) {
        NSString *home=appContainer(identifier,NULL);
        NSString *path=WAStatusPathForDocuments(WADocumentsDirectoryForContainer(home));
        if (path.length && unlink(path.fileSystemRepresentation)<0 && errno!=ENOENT) removed=NO;
    }
    [self showMessage:removed?@"Results cleared. Fully close and reopen WhatsApp to collect new results.":@"Old results are invalidated, but a report file could not be removed. Reopen WhatsApp to collect new results."];
}
@end
