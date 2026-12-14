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
@interface UIResponder : NSObject
@property(assign) UIResponder *nextResponder;
@end
@implementation UIResponder @end
@interface UIView : UIResponder
@property(assign) UIView *window;
- (void)didMoveToWindow;
@property BOOL hidden;
@property(copy) NSArray *subviews;
@end
@implementation UIView
- (void)didMoveToWindow {}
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
@interface UIViewController : UIResponder
@property(copy) NSString *title;
- (void)presentViewController:(UIViewController *)target animated:(BOOL)animated completion:(void (^)(void))completion;
@property(strong) UIView *viewIfLoaded;
- (void)viewDidLayoutSubviews;
@end
static int presentations;
@implementation UIViewController
- (void)presentViewController:(UIViewController *)target animated:(BOOL)animated completion:(void (^)(void))completion { presentations++; if (completion) completion(); }
- (void)viewDidLayoutSubviews {}
@end
enum { UIAlertControllerStyleAlert=1 };
@interface UIAlertAction : NSObject
@property(copy) NSString *title;
@end
@implementation UIAlertAction @end
@interface UIAlertController : UIViewController
@property NSInteger preferredStyle;
@property(copy) NSArray *actions;
@property(copy) NSArray *textFields;
@property(copy) NSString *message;
@end
@implementation UIAlertController @end
@interface WAChatListController : UIViewController @end
@implementation WAChatListController @end
'''
checks = r'''
@interface WAExpiredBuildViewController:UIViewController @end
@implementation WAExpiredBuildViewController @end
@interface WADeviceNotSupportedViewController:UIViewController @end
@implementation WADeviceNotSupportedViewController @end
@interface PromoFixture:NSObject
@property(strong) id qpCreative;
@property(copy) NSString *title;
@end
@implementation PromoFixture @end
@interface WAQuickPromotionsManager:NSObject
- (id)pick:(id)s trigger:(id)t list:(NSArray *)items;
@end
@implementation WAQuickPromotionsManager
- (id)pick:(id)s trigger:(id)t list:(NSArray *)items { return items.firstObject; }
@end
@interface WABannersManager:NSObject
@property(strong) id eligibleBannerCell;
@end
@implementation WABannersManager @end
@interface WDSBanner:UIView
- (void)layoutSubviews;
@end
@implementation WDSBanner
- (void)layoutSubviews {}
@end
int main(void) { @autoreleasepool {
    PromoFixture *promo=[PromoFixture new], *creative=[PromoFixture new];
    promo.qpCreative=creative;
    creative.title=@"iOS update required";
    NSObject *ordinary=[NSObject new];
    NSArray *items=@[promo,ordinary];
    assert([filteredList(items) count]==1 && items.count==2);
    WAInstallPromotionFilter(@"pick:trigger:list:",NO,YES);
    assert([[WAQuickPromotionsManager new] pick:nil trigger:nil list:items]==ordinary);
    creative.title=@"Backup available";
    assert(filteredList(items)==items);
    WAInstallBannerCellFilter(@"eligibleBannerCell");
    WABannersManager *manager=[WABannersManager new];
    UITableViewCell *noticeCell=[UITableViewCell new];
    UILabel *message=[UILabel new];
    noticeCell.subviews=@[message]; manager.eligibleBannerCell=noticeCell;
    message.text=@"iOS update required";
    assert(!manager.eligibleBannerCell);
    WAInstallBannerLayoutFilter();
    WDSBanner *layout=[WDSBanner new];
    layout.subviews=@[message]; [layout layoutSubviews]; assert(layout.hidden);
    message.text=@"Backup available";
    [layout layoutSubviews]; assert(!layout.hidden);
    assert(manager.eligibleBannerCell==noticeCell);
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
    notice.hidden=NO; notice.nextResponder=chats; notice.window=notice;
    label.text=@"Update to the latest version of iOS";
    [notice didMoveToWindow]; assert(notice.hidden);
    WAInstallUpdateAlertFilter(YES,YES);
    [chats presentViewController:[WADeviceNotSupportedViewController new] animated:NO completion:nil];
    assert(presentations==1);
    presentations=0;
    [chats presentViewController:[WAExpiredBuildViewController new] animated:NO completion:nil];
    assert(presentations==0);
    UIAlertController *alert=[UIAlertController new]; alert.preferredStyle=UIAlertControllerStyleAlert;
    UIAlertAction *ok=[UIAlertAction new]; ok.title=@"OK"; alert.actions=@[ok];
    alert.message=label.text;
    __block BOOL completed=NO;
    [chats presentViewController:alert animated:NO completion:^{ completed=YES; }];
    assert(completed && presentations==0);
    ok.title=@"Continue"; [chats presentViewController:alert animated:NO completion:nil];
    assert(presentations==1);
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
