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

static BOOL isUpdateText(NSString *text) {
    if (!text.length) return NO;
    for (NSString *phrase in @[@"iOS update required", @"update your software to protect your account",
                               @"stop supporting this version of iOS", @"update your phone’s software",
                               @"update your phone to a newer version of iOS", @"update your phone's software", @"stop supporting your version of iOS",
                               @"update to the latest version of iOS", @"unsupported version of iOS"]) {
        if ([text localizedCaseInsensitiveContainsString:phrase]) return YES;
    }
    return NO;
}

static BOOL containsUpdateMessage(UIView *view, NSUInteger depth) {
    if (depth > 8 || skipContent(view)) return NO;
    NSString *text=nil;
    if ([view isKindOfClass:UILabel.class]) text=((UILabel *)view).text;
    else if ([view isKindOfClass:UITextView.class]) text=((UITextView *)view).text;
    if (isUpdateText(text)) return YES;
    for (UIView *child in view.subviews)
        if (containsUpdateMessage(child,depth+1)) return YES;
    return NO;
}

static BOOL isNoticeView(UIView *view) {
    NSString *name=NSStringFromClass(view.class);
    return [name containsString:@"Banner"] || [name containsString:@"Notice"] || [name containsString:@"Promotion"];
}

static BOOL isChatList(UIViewController *controller) {
    NSString *name=NSStringFromClass(controller.class);
    return [name containsString:@"ChatList"] && ![name containsString:@"Conversation"];
}

static void updateBanners(UIView *view, NSUInteger depth) {
    if (!view || depth > 12 || skipContent(view)) return;
    if (isNoticeView(view)) {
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
    SEL attached=@selector(didMoveToWindow);
    Method move=class_getInstanceMethod(UIView.class,attached);
    IMP previous=method_getImplementation(move);
    method_setImplementation(move,imp_implementationWithBlock(^(UIView *view) {
        ((void (*)(id,SEL))previous)(view,attached);
        if (!view.window || !isNoticeView(view)) return;
        for (UIResponder *parent=view.nextResponder;parent;parent=parent.nextResponder) {
            if ([parent isKindOfClass:UIView.class] && skipContent((UIView *)parent)) return;
            if ([parent isKindOfClass:UIViewController.class]) {
                if (isChatList((UIViewController *)parent)) updateBanners(view,0);
                return;
            }
        }
    }));
    SEL selector=@selector(viewDidLayoutSubviews);
    Method method=class_getInstanceMethod(UIViewController.class,selector);
    if (!method) return;
    IMP original=method_getImplementation(method);
    IMP replacement=imp_implementationWithBlock(^(UIViewController *controller) {
        ((void (*)(id,SEL))original)(controller,selector);
        if (isChatList(controller))
            updateBanners(controller.viewIfLoaded,0);
    });
    method_setImplementation(method,replacement);
}

void WAInstallUpdateAlertFilter(BOOL alerts, BOOL screens) {
    if (!alerts && !screens) return;
    SEL present=@selector(presentViewController:animated:completion:);
    Method method=class_getInstanceMethod(UIViewController.class,present);
    IMP original=method_getImplementation(method);
    method_setImplementation(method,imp_implementationWithBlock(^(UIViewController *sender, UIViewController *target, BOOL animated, void (^completion)(void)) {
        if (screens && target) {
            NSString *name=NSStringFromClass(object_getClass(target));
            if ([@[@"WAExpiredBuildViewController",@"WABuildExpiredViewController",
                   @"WAOSDeprecatedViewController",@"WAPlatformDeprecatedViewController",
                   @"WAUnsupportedOSViewController"] containsObject:name]) {
                if (completion) completion();
                return;
            }
        }
        if (alerts && [target isKindOfClass:UIAlertController.class]) {
            UIAlertController *alert=(UIAlertController *)target;
            UIAlertAction *button=alert.actions.firstObject;
            if (alert.preferredStyle==UIAlertControllerStyleAlert && alert.actions.count==1 &&
                !alert.textFields.count && ([button.title isEqualToString:@"OK"] || [button.title isEqualToString:@"Dismiss"]) &&
                (isUpdateText(alert.title) || isUpdateText(alert.message))) {
                if (completion) completion();
                return;
            }
        }
        ((void (*)(id,SEL,id,BOOL,void (^)(void)))original)(sender,present,target,animated,completion);
    }));
}
