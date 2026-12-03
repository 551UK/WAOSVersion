#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <string.h>

static char hiddenByWAOSVersion;

static BOOL skipContent(UIView *view) {
    return [view isKindOfClass:UITableViewCell.class] ||
           [view isKindOfClass:UICollectionViewCell.class] ||
           [view isKindOfClass:UINavigationBar.class] ||
           [view isKindOfClass:UITabBar.class];
}

static BOOL containsUpdateMessage(UIView *view, NSUInteger depth) {
    if (depth > 8 || skipContent(view)) return NO;
    NSString *text=nil;
    if ([view isKindOfClass:UILabel.class]) text=((UILabel *)view).text;
    else if ([view isKindOfClass:UITextView.class]) text=((UITextView *)view).text;
    for (NSString *phrase in @[@"iOS update required", @"update your software to protect your account",
                               @"stop supporting this version of iOS", @"update your phone’s software",
                               @"update your phone to a newer version of iOS", @"update your phone's software"]) {
        if ([text localizedCaseInsensitiveContainsString:phrase]) return YES;
    }
    for (UIView *child in view.subviews)
        if (containsUpdateMessage(child,depth+1)) return YES;
    return NO;
}

static void updateBanners(UIView *view, NSUInteger depth) {
    if (!view || depth > 12 || skipContent(view)) return;
    NSString *name=NSStringFromClass(view.class);
    if ([name containsString:@"Banner"] || [name containsString:@"Notice"] || [name containsString:@"Promotion"]) {
        BOOL owned=objc_getAssociatedObject(view,&hiddenByWAOSVersion)!=nil;
        if (containsUpdateMessage(view,0)) {
            if (!view.hidden) {
                objc_setAssociatedObject(view,&hiddenByWAOSVersion,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                view.hidden=YES;
            }
            return;
        }
        if (owned) {
            objc_setAssociatedObject(view,&hiddenByWAOSVersion,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.hidden=NO;
        }
    }
    for (UIView *child in view.subviews) updateBanners(child,depth+1);
}

static BOOL bannerIneligible(id receiver, SEL command) { return NO; }
static void ignoreExpiryWarning(id receiver, SEL command, id sender) {}
static void ignoreDatedExpiryWarning(id receiver, SEL command, id sender, id date) {}

static void installNoticeMethod(Class cls, SEL selector, IMP replacement, unsigned int arguments, BOOL returnsBool) {
    Method method=cls ? class_getInstanceMethod(cls,selector) : NULL;
    if (!method || method_getNumberOfArguments(method)!=arguments) return;
    char type[32]={0};
    method_getReturnType(method,type,sizeof(type));
    if (returnsBool ? (strcmp(type,"B") && strcmp(type,"c")) : strcmp(type,"v")) return;
    for (unsigned int i=2;i<arguments;i++) {
        method_getArgumentType(method,i,type,sizeof(type));
        if (type[0]!='@' || type[1]=='?') return;
    }
    class_replaceMethod(cls,selector,replacement,method_getTypeEncoding(method));
}

void WAInstallExpiryWarningFilter(void) {
    Class root=NSClassFromString(@"WARootViewController");
    installNoticeMethod(root,NSSelectorFromString(@"showWarningIfBuildExpiredFrom:"),(IMP)ignoreExpiryWarning,3,NO);
    installNoticeMethod(root,NSSelectorFromString(@"showWarningIfBuildExpiredFrom:appExpirationDate:"),(IMP)ignoreDatedExpiryWarning,4,NO);
}

// Run after the chat list lays out its notices, including notices added after launch.
void WAInstallChatListBannerFilter(void) {
    installNoticeMethod(NSClassFromString(@"WADeprecationBanner"),NSSelectorFromString(@"isEligible"),(IMP)bannerIneligible,2,YES);
    SEL selector=@selector(viewDidLayoutSubviews);
    Method method=class_getInstanceMethod(UIViewController.class,selector);
    if (!method) return;
    IMP original=method_getImplementation(method);
    IMP replacement=imp_implementationWithBlock(^(UIViewController *controller) {
        ((void (*)(id,SEL))original)(controller,selector);
        NSString *name=NSStringFromClass(controller.class);
        if ([name containsString:@"ChatList"] && ![name containsString:@"Conversation"])
            updateBanners(controller.viewIfLoaded,0);
    });
    method_setImplementation(method,replacement);
}
