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
int main(void) { @autoreleasepool {
    assert(isUpdateText(@"iOS update required")); // English
    assert(isUpdateText(@"iOS अपडेट करना ज़रूरी है")); // Hindi
    assert(isUpdateText(@"Se requiere una actualización de iOS")); // Spanish
    assert(isUpdateText(@"Mise à jour d’iOS requise")); // French
    assert(isUpdateText(@"iOS-Update erforderlich")); // German
    assert(isUpdateText(@"Aggiornamento di iOS richiesto")); // Italian
    assert(isUpdateText(@"Atualização do iOS necessária")); // Portuguese
    assert(isUpdateText(@"iOS-update vereist")); // Dutch
    assert(isUpdateText(@"Wymagana aktualizacja iOS")); // Polish
    assert(isUpdateText(@"Требуется обновление iOS")); // Russian
    assert(isUpdateText(@"Потрібне оновлення iOS")); // Ukrainian
    assert(isUpdateText(@"iOS güncellemesi gerekiyor")); // Turkish
    assert(isUpdateText(@"يلزم تحديث iOS")); // Arabic
    assert(isUpdateText(@"iOS اپ ڈیٹ درکار ہے")); // Urdu
    assert(isUpdateText(@"iOS আপডেট করা প্রয়োজন")); // Bengali
    assert(isUpdateText(@"به‌روزرسانی iOS لازم است")); // Persian
    assert(isUpdateText(@"Pembaruan iOS diperlukan")); // Indonesian
    assert(isUpdateText(@"Kemas kini iOS diperlukan")); // Malay
    assert(isUpdateText(@"Cần cập nhật iOS")); // Vietnamese
    assert(isUpdateText(@"จำเป็นต้องอัปเดต iOS")); // Thai
    assert(isUpdateText(@"需要更新iOS")); // Chinese simplified
    assert(isUpdateText(@"需要更新iOS")); // Chinese traditional
    assert(isUpdateText(@"iOSのアップデートが必要")); // Japanese
    assert(isUpdateText(@"iOS 업데이트 필요")); // Korean
    assert(isUpdateText(@"iOS-uppdatering krävs")); // Swedish
    assert(isUpdateText(@"iOS-oppdatering kreves")); // Norwegian
    assert(isUpdateText(@"iOS-opdatering påkrævet")); // Danish
    assert(isUpdateText(@"iOS-päivitys vaaditaan")); // Finnish
    assert(isUpdateText(@"Απαιτείται ενημέρωση iOS")); // Greek
    assert(isUpdateText(@"Este necesară actualizarea iOS")); // Romanian
    assert(isUpdateText(@"Je vyžadována aktualizace iOS")); // Czech
    assert(isUpdateText(@"נדרש עדכון iOS")); // Hebrew
    assert(isUpdateText(@"iOS புதுப்பிப்பு தேவை")); // Tamil
    assert(isUpdateText(@"iOS అప్‌డేట్ అవసరం")); // Telugu
    assert(isUpdateText(@"iOS अपडेट करणे आवश्यक आहे")); // Marathi
    assert(isUpdateText(@"iOS અપડેટ જરૂરી છે")); // Gujarati
    assert(isUpdateText(@"iOS ਅੱਪਡੇਟ ਦੀ ਲੋੜ ਹੈ")); // Punjabi
    assert(isUpdateText(@"iOS ಅಪ್‌ಡೇಟ್ ಅಗತ್ಯವಿದೆ")); // Kannada
    assert(isUpdateText(@"iOS അപ്‌ഡേറ്റ് ആവശ്യമാണ്")); // Malayalam
    assert(isUpdateText(@"Sasisho la iOS linahitajika")); // Swahili
    assert(isUpdateText(@"Kailangan ang update ng iOS")); // Filipino
    assert(!isUpdateText(@"iOS version 16.3"));
    assert(!isUpdateText(@"Update WhatsApp"));
    assert(!isUpdateText(@"Your backup is ready"));
    assert(!isUpdateText(@"Actualiza WhatsApp"));
    assert(!isUpdateText(@"Mettre à jour WhatsApp"));
    assert(!isUpdateText(@"WhatsApp aktualisieren"));
    assert(!isUpdateText(@"WhatsApp अपडेट करें"));
    assert(!isUpdateText(@"iOSのバージョン"));
    assert(!isUpdateText(@"تحديث واتساب"));
    assert(!isUpdateText(@"iOS 版本"));
    assert(!isAcknowledgement(@"Update") && !isAcknowledgement(@"Continue"));
    assert(isAcknowledgement(@"ठीक है") && isAcknowledgement(@"Aceptar"));
    WADeprecationBanner *banner=[WADeprecationBanner new];
    WARootViewController *root=[WARootViewController new];
    assert(banner.isEligible);
    // The decision-level spoof is a separate function (separate toggle) from
    // the view-hide filter, so hide and spoof can be tested independently.
    WAInstallBannerEligibilitySpoof();
    assert(!banner.isEligible);
    WAInstallChatListBannerFilter();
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
    ok.title=@"Aceptar"; alert.message=@"Se requiere una actualización de iOS";
    [chats presentViewController:alert animated:NO completion:nil]; assert(presentations==0);
    label.text=@"iOS अपडेट करना ज़रूरी है";
    [chats viewDidLayoutSubviews]; assert(notice.hidden);
    label.text=@"Your backup is ready";
    [chats viewDidLayoutSubviews]; assert(!notice.hidden);
    ok.title=@"Continue"; [chats presentViewController:alert animated:NO completion:nil];
    assert(presentations==1);
    notice.hidden=NO;
    UITableViewCell *cell=[UITableViewCell new]; cell.subviews=@[notice];
    chats.viewIfLoaded=cell; label.text=@"iOS Update Required";
    // The periodic layout walk still skips cells for speed, so it does not
    // hide a banner nested inside one.
    [chats viewDidLayoutSubviews]; assert(!notice.hidden);
    // But a banner inside a cell IS caught by walking up responders when it
    // enters the window: the cell no longer bails the search (only nav/tab
    // bars do). This is the path that hides WhatsApp's cell-hosted banner.
    notice.nextResponder=cell; cell.nextResponder=chats; notice.window=notice;
    [notice didMoveToWindow]; assert(notice.hidden);
    // A nav bar in the responder chain still suppresses hiding.
    notice.hidden=NO; UINavigationBar *bar=[UINavigationBar new];
    notice.nextResponder=bar; bar.nextResponder=chats; notice.window=notice;
    [notice didMoveToWindow]; assert(!notice.hidden);
} return 0; }
'''
with tempfile.TemporaryDirectory() as directory:
    path = Path(directory) / 'banner.m'
    path.write_text(source.replace('#import <UIKit/UIKit.h>', fixture) + checks)
    exe = path.with_suffix('')
    subprocess.run(['clang', '-fblocks', '-framework', 'Foundation', str(path), '-o', str(exe)], check=True)
    subprocess.run([str(exe)], check=True)

