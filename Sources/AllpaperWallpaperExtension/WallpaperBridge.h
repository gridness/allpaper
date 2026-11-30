// SPDX-License-Identifier: MPL-2.0

#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <bsm/libbsm.h>

@interface NSXPCConnection (WallpaperAgentIdentity)
@property (readonly) audit_token_t auditToken;
@end

@interface CAContext : NSObject
@property (readonly) unsigned int contextId;
@property (retain) CALayer *layer;
+ (nullable instancetype)remoteContextWithOptions:(NSDictionary * _Nonnull)options NS_SWIFT_NAME(makeRemote(options:));
@end

// Core Animation's host layer can present the same video context on several displays.
@interface CALayerHost : CALayer
@property unsigned int contextId;
@end

// WallpaperAgent's Objective-C XPC interface. Payload classes come from
// WallpaperExtensionKit and are allowed individually for each argument.
@protocol WallpaperExtensionXPCProtocol <NSObject>
- (void)acquireWithId:(id _Nullable)identifier request:(id _Nullable)request
               reply:(void (^ _Nonnull)(id _Nullable, NSError * _Nullable))reply;
- (void)updateWithId:(id _Nullable)identifier request:(id _Nullable)request
              reply:(void (^ _Nonnull)(NSError * _Nullable))reply;
- (void)invalidateWithId:(id _Nullable)identifier reply:(void (^ _Nonnull)(NSError * _Nullable))reply;
- (void)snapshotWithId:(id _Nullable)identifier
                reply:(void (^ _Nonnull)(id _Nullable, NSError * _Nullable))reply;
- (void)provideSettingsViewModelsWithContentTypes:(id _Nullable)types
                                            reply:(void (^ _Nonnull)(id _Nullable, NSError * _Nullable))reply;
- (void)selectedChoicesDidChangeFor:(id _Nullable)choices reply:(void (^ _Nonnull)(NSError * _Nullable))reply;
- (void)isChoiceDownloadedWith:(id _Nullable)choice reply:(void (^ _Nonnull)(BOOL, NSError * _Nullable))reply;
- (void)canSkipShuffledContentWithId:(id _Nullable)identifier
                              reply:(void (^ _Nonnull)(BOOL, NSError * _Nullable))reply;
- (void)handleNotificationWithNamed:(id _Nullable)name reply:(void (^ _Nonnull)(NSError * _Nullable))reply;
@end
