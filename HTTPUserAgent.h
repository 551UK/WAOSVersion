#import <Foundation/Foundation.h>

// Preserve the app version, device and all optional suffixes. Unknown formats
// pass through unchanged; never manufacture a complete application identity.
static inline NSString *WAHTTPUserAgentWithVersion(NSString *agent, NSString *target) {
    if (![agent isKindOfClass:NSString.class] || agent.length>4096 ||
        (![agent hasPrefix:@"WhatsApp/"] && ![agent hasPrefix:@"WhatsAppBusiness/"] && ![agent hasPrefix:@"WhatsAppSMB/"]) || ![target isKindOfClass:NSString.class]) return agent;
    if ([target rangeOfString:@"^[1-9][0-9]{0,2}\\.[0-9]{1,3}(\\.[0-9]{1,3})?\\z"
                      options:NSRegularExpressionSearch].location==NSNotFound) return agent;
    NSRange token=[agent rangeOfString:@"(?<= )[iI]OS/[0-9]+(?:\\.[0-9]+){1,2}(?= |$)"
                              options:NSRegularExpressionSearch];
    if (token.location==NSNotFound) return agent;
    if ([agent rangeOfString:@" iOS/" options:NSCaseInsensitiveSearch].location!=token.location-1) return agent;
    NSRange remaining=NSMakeRange(NSMaxRange(token),agent.length-NSMaxRange(token));
    if ([agent rangeOfString:@" iOS/" options:NSCaseInsensitiveSearch range:remaining].location!=NSNotFound) return agent;
    NSRange value=NSMakeRange(token.location+4,token.length-4);
    return [agent stringByReplacingCharactersInRange:value withString:target];
}

