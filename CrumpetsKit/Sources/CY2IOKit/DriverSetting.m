// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

#include "CY2IOKit.h"

#include <TargetConditionals.h>
#include <stdio.h>

#if TARGET_OS_IOS
#import <Foundation/Foundation.h>
#import <SystemExtensions/SystemExtensions.h>

// NSError's own description prints the address of an underlying error, so it differs each time the same failure
// repeats, and the caller would take each repeat for a new failure.
static NSString *describe(NSError *error)
{
    NSMutableArray<NSString *> *chain = [NSMutableArray array];
    for (NSError *link = error; [link isKindOfClass:NSError.class]; link = link.userInfo[NSUnderlyingErrorKey])
        [chain addObject:[NSString stringWithFormat:@"%@ %ld: %@", link.domain, (long)link.code,
                                                    link.localizedDescription]];
    return [chain componentsJoinedByString:@"; underlying "];
}
#endif

int32_t y2io_driver_setting(const char *app_bundle_id, const char *driver_bundle_id, char *failure, size_t capacity)
{
    if (capacity)
        failure[0] = 0;
#if TARGET_OS_IOS
    if (@available(iOS 27, *))
    {
        @autoreleasepool
        {
            NSString *app = @(app_bundle_id);
            NSString *driver = @(driver_bundle_id);
            // The query can throw an Objective-C exception on a supported iPad (FB18662136), which would
            // otherwise end the app.
            @try
            {
                NSError *error = nil;
                NSSet<OSSystemExtensionProperties *> *extensions =
                    [OSSystemExtensionsWorkspace.sharedWorkspace systemExtensionsForApplicationWithBundleID:app
                                                                                                       error:&error];
                if (!extensions)
                {
                    snprintf(failure, capacity, "%s", error ? describe(error).UTF8String : "No result and no error");
                    return Y2IO_DRIVER_SETTING_UNKNOWN;
                }
                // A set has no order: if it lists two versions of the driver, the first match differs from call to
                // call.
                BOOL listed = NO;
                for (OSSystemExtensionProperties *extension in extensions)
                {
                    if (![extension.bundleIdentifier isEqualToString:driver])
                        continue;
                    if (extension.isEnabled)
                        return Y2IO_DRIVER_SETTING_ON;
                    listed = YES;
                }
                if (listed)
                    return Y2IO_DRIVER_SETTING_OFF;
                snprintf(failure, capacity, "%lu system extensions listed, none of them %s",
                         (unsigned long)extensions.count, driver_bundle_id);
            }
            @catch (NSException *exception)
            {
                snprintf(failure, capacity, "%s: %s", exception.name.UTF8String,
                         exception.reason ? exception.reason.UTF8String : "no reason");
            }
        }
    }
#else
    (void)app_bundle_id;
    (void)driver_bundle_id;
#endif
    return Y2IO_DRIVER_SETTING_UNKNOWN;
}
