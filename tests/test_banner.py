"""Run the actual banner callback against lightweight view fixtures on macOS."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'WABanner.m').read_text()
fixture = r'''
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <assert.h>
@interface UIView : NSObject
@property BOOL hidden;
@property(copy) NSArray *subviews;
@end
@implementation UIView
@end
#define VIEW(name) @interface name : UIView @end @implementation name @end
VIEW(UITableViewCell) VIEW(UICollectionViewCell) VIEW(UINavigationBar) VIEW(UITabBar)
VIEW(WANoticeView)
@interface WADeprecationBanner : UIView
- (BOOL)isEligible;
@end
@implementation WADeprecationBanner
- (BOOL)isEligible { return YES; }
@end
static int reminders;
@interface WARootViewController : NSObject
- (void)showWarningIfBuildExpiredFrom:(id)sender;
- (void)showWarningIfBuildExpiredFrom:(id)sender appExpirationDate:(id)date;
@end
@implementation WARootViewController
- (void)showWarningIfBuildExpiredFrom:(id)sender { reminders++; }
- (void)showWarningIfBuildExpiredFrom:(id)sender appExpirationDate:(id)date { reminders++; }
@end
@interface UILabel : UIView
@property(copy) NSString *text;
@end
@implementation UILabel
@end
@interface UITextView : UILabel @end
@implementation UITextView @end
@interface UIViewController : NSObject
@property(strong) UIView *viewIfLoaded;
- (void)viewDidLayoutSubviews;
@end
@implementation UIViewController
- (void)viewDidLayoutSubviews {}
@end
@interface WAChatListController : UIViewController @end
@implementation WAChatListController @end
'''
checks = r'''
int main(void) { @autoreleasepool {
    WADeprecationBanner *banner=[WADeprecationBanner new];
    WARootViewController *root=[WARootViewController new];
    assert(banner.isEligible);
    WAInstallChatListBannerFilter();
    assert(!banner.isEligible);
    [root showWarningIfBuildExpiredFrom:nil];
    [root showWarningIfBuildExpiredFrom:nil appExpirationDate:nil];
    assert(reminders==2);
    WAInstallExpiryWarningFilter();
    [root showWarningIfBuildExpiredFrom:nil];
    [root showWarningIfBuildExpiredFrom:nil appExpirationDate:nil];
    assert(reminders==2);
    UIViewController *other=[UIViewController new];
    WAChatListController *chats=[WAChatListController new];
    WANoticeView *notice=[WANoticeView new];
    UILabel *label=[UILabel new]; notice.subviews=@[label];
    chats.viewIfLoaded=other.viewIfLoaded=notice;
    label.text=@"iOS Update Required";
    [other viewDidLayoutSubviews]; assert(!notice.hidden);
    [chats viewDidLayoutSubviews]; assert(notice.hidden);
    label.text=@"Your backup is ready";
    [chats viewDidLayoutSubviews]; assert(!notice.hidden);
    notice.hidden=YES;
    [chats viewDidLayoutSubviews]; assert(notice.hidden);
    notice.hidden=NO;
    UITableViewCell *cell=[UITableViewCell new]; cell.subviews=@[notice];
    chats.viewIfLoaded=cell; label.text=@"iOS Update Required";
    [chats viewDidLayoutSubviews]; assert(!notice.hidden);
} return 0; }
'''
with tempfile.TemporaryDirectory() as directory:
    path = Path(directory) / 'banner.m'
    path.write_text(source.replace('#import <UIKit/UIKit.h>', fixture) + checks)
    exe = path.with_suffix('')
    subprocess.run(['clang', '-fblocks', '-framework', 'Foundation', str(path), '-o', str(exe)], check=True)
    subprocess.run([str(exe)], check=True)
