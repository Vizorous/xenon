#import "catch.h"
id SafeGet(NSObject *o, NSString *k) { @try { return [o valueForKey:k]; } @catch (id e) { return @"<exception>"; } }
BOOL SafeSet(NSObject *o, NSString *k, id v) { @try { [o setValue:v forKey:k]; return YES; } @catch (id e) { return NO; } }
