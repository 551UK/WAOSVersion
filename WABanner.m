#import <UIKit/UIKit.h>
#import <objc/runtime.h>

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
                               @"update your phone's software"]) {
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

// Run after the chat list lays out its notices, including notices added after launch.
void WAInstallChatListBannerFilter(void) {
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
