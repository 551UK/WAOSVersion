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

// Only inspect known object-valued properties on promotion models.
static Method checkedMethod(Class cls, SEL sel, unsigned args, const char *result) {
    Method m=cls ? class_getInstanceMethod(cls,sel) : NULL;
    if (!m || method_getNumberOfArguments(m)!=args+2) return NULL;
    char type[64]={0};
    method_getReturnType(m,type,sizeof(type));
    if (strcmp(type,result)) return NULL;
    for (unsigned i=0;i<args;i++) {
        method_getArgumentType(m,i+2,type,sizeof(type));
        if (strcmp(type,"@")) return NULL;
    }
    return m;
}

static id promoValue(id item, NSString *field) {
    Class cls=object_getClass(item);
    if (!cls || class_isMetaClass(cls)) return nil;
    Class root=cls;
    while (class_getSuperclass(root)) root=class_getSuperclass(root);
    if (root!=NSObject.class) return nil;
    SEL sel=NSSelectorFromString(field);
    Method m=checkedMethod(cls,sel,0,"@");
    if (!m) return nil;
    @try { return ((id(*)(id,SEL))method_getImplementation(m))(item,sel); }
    @catch (NSException *exception) { return nil; }
}

static BOOL promoText(id value) {
    return [value isKindOfClass:NSString.class] && [value length]<=4096 &&
        (isUpdateText(value) || [value localizedCaseInsensitiveContainsString:@"no longer supports older versions of iOS"] ||
         [value localizedCaseInsensitiveContainsString:@"Settings > General > Software Update"]);
}

static BOOL updatePromotion(id item) {
    id creative=promoValue(item,@"qpCreative");
    if (!creative) return NO;
    for (NSString *field in @[@"title",@"content",@"header",@"footer"])
        if (promoText(promoValue(creative,field))) return YES;
    for (NSString *field in @[@"primaryAction",@"secondaryAction"]) {
        id action=promoValue(creative,field);
        if (promoText(promoValue(action,@"title"))) return YES;
        for (NSString *key in @[@"URL",@"fallbackURL"]) {
            id raw=promoValue(action,key);
            NSURL *url=[raw isKindOfClass:NSURL.class] ? raw :
                ([raw isKindOfClass:NSString.class] ? [NSURL URLWithString:raw] : nil);
            if ([url.host.lowercaseString isEqual:@"faq.whatsapp.com"]) {
                if ([url.path containsString:@"supported-operating-systems"]) return YES;
                for (NSString *part in url.pathComponents)
                    if ([@[@"235550611220347",@"525561442958906",@"1464212650794302"] containsObject:part]) return YES;
            }
            if ([url.scheme.lowercaseString hasSuffix:@"prefs"] &&
                [url.absoluteString containsString:@"SOFTWARE_UPDATE"]) return YES;
        }
    }
    id bullets=promoValue(creative,@"bulletListArray");
    if ([bullets isKindOfClass:NSArray.class])
        for (id bullet in bullets)
            if (promoText(promoValue(bullet,@"title")) || promoText(promoValue(bullet,@"subtitle"))) return YES;
    return NO;
}

static id filteredList(id list) {
    if (![list isKindOfClass:NSArray.class]) return list;
    NSMutableIndexSet *removed=[NSMutableIndexSet indexSet];
    NSUInteger i=0;
    for (id value in list) {
        if (updatePromotion(value)) [removed addIndex:i];
        i++;
    }
    if (!removed.count) return list;
    NSMutableArray *copy=[NSMutableArray arrayWithArray:list];
    [copy removeObjectsAtIndexes:removed];
    return copy;
}

void WAInstallPromotionFilter(NSString *name, BOOL list, BOOL ordered) {
    Class cls=NSClassFromString(@"WAQuickPromotionsManager");
    SEL sel=NSSelectorFromString(name);
    Method m=checkedMethod(cls,sel,ordered?3:2,"@");
    if (!m) return;
    IMP original=method_getImplementation(m), hook;
    if (ordered) {
        hook=imp_implementationWithBlock(^id(id receiver,id surface,id trigger,id choices) {
            id value=((id(*)(id,SEL,id,id,id))original)(receiver,sel,surface,trigger,filteredList(choices));
            return updatePromotion(value) ? nil : value;
        });
    } else {
        hook=imp_implementationWithBlock(^id(id receiver,id surface,id trigger) {
            id value=((id(*)(id,SEL,id,id))original)(receiver,sel,surface,trigger);
            if (list) return filteredList(value);
            return updatePromotion(value) ? nil : value;
        });
    }
    class_replaceMethod(cls,sel,hook,method_getTypeEncoding(m));
}

void WAInstallBannerCellFilter(NSString *name) {
    Class cls=NSClassFromString(@"WABannersManager");
    SEL sel=NSSelectorFromString(name);
    Method m=checkedMethod(cls,sel,0,"@");
    if (!m) return;
    IMP original=method_getImplementation(m);
    IMP hook=imp_implementationWithBlock(^id(id receiver) {
        id cell=((id(*)(id,SEL))original)(receiver,sel);
        // Only the banner manager's returned cell, never arbitrary chat cells.
        if ([NSThread isMainThread] && [cell isKindOfClass:UIView.class])
            for (UIView *child in ((UIView *)cell).subviews)
                if (containsUpdateMessage(child,0)) return nil;
        return cell;
    });
    class_replaceMethod(cls,sel,hook,method_getTypeEncoding(m));
}

void WAInstallBannerLayoutFilter(void) {
    Class cls=NSClassFromString(@"WDSBanner");
    SEL sel=NSSelectorFromString(@"layoutSubviews");
    Method m=checkedMethod(cls,sel,0,"v");
    if (!m || ![cls isSubclassOfClass:UIView.class]) return;
    IMP original=method_getImplementation(m);
    IMP hook=imp_implementationWithBlock(^(UIView *view) {
        ((void(*)(id,SEL))original)(view,sel);
        updateBanners(view,0);
    });
    class_replaceMethod(cls,sel,hook,method_getTypeEncoding(m));
}
