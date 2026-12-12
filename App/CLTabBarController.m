//
//  CLTabBarController.m
//  Cleaner 1.0 — 4-tab navigation (总览 / 快捷清理 / 文件管理 / 应用管理) + top-right Settings.
//

#import "CLTabBarController.h"
#import "CLHomeViewController.h"
#import "CLCleanerViewController.h"
#import "CLFileManagerViewController.h"
#import "CLAppsViewController.h"
#import "CLLaunchServices.h"
#import "CLUI.h"

@implementation CLTabBarController

- (void)viewDidLoad
{
    [super viewDidLoad];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ cl_load_display_names(); });
    self.tabBar.tintColor = UIColor.systemBlueColor;
    self.delegate = self;

    CLHomeViewController *home = [CLHomeViewController new];
    __weak typeof(self) weakSelf = self;
    home.goToClean = ^{ weakSelf.selectedIndex = 1; };
    CLCleanerViewController *cleaner = [CLCleanerViewController new];
    CLFileManagerViewController *files = [CLFileManagerViewController new];
    CLAppsViewController *apps = [CLAppsViewController new];

    UINavigationController *homeNav = [[UINavigationController alloc] initWithRootViewController:home];
    homeNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"总览"
                                                       image:[UIImage systemImageNamed:@"house.fill"]
                                                         tag:0];
    UINavigationController *cleanNav = [[UINavigationController alloc] initWithRootViewController:cleaner];
    cleanNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"快捷清理"
                                                        image:[UIImage systemImageNamed:@"trash.fill"]
                                                          tag:1];
    UINavigationController *filesNav = [[UINavigationController alloc] initWithRootViewController:files];
    filesNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"文件管理"
                                                        image:[UIImage systemImageNamed:@"folder.fill"]
                                                          tag:2];
    UINavigationController *appsNav = [[UINavigationController alloc] initWithRootViewController:apps];
    appsNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"应用管理"
                                                       image:[UIImage systemImageNamed:@"square.grid.2x2.fill"]
                                                         tag:3];
    self.viewControllers = @[homeNav, cleanNav, filesNav, appsNav];
}

- (void)tabBarController:(UITabBarController *)tabBarController
 didSelectViewController:(UIViewController *)viewController
{
    (void)tabBarController;
    if (!self.view.window) return;
    if ([viewController isKindOfClass:UINavigationController.class]) {
        UIViewController *root = ((UINavigationController *)viewController).viewControllers.firstObject;
        if ([root isKindOfClass:CLCleanerViewController.class]) return;
    }
    [UIView transitionWithView:viewController.view duration:0.18
                       options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{}
                    completion:nil];
}

// cleaner://clean and cleaner://scan
- (void)handleShortcutURL:(NSURL *)url
{
    if (![[url.scheme lowercaseString] isEqualToString:@"cleaner"]) return;
    NSString *action = url.host.lowercaseString;
    if (![action isEqualToString:@"clean"] && ![action isEqualToString:@"scan"]) return;
    UINavigationController *cleanNav = (UINavigationController *)self.viewControllers[1];
    if (![cleanNav isKindOfClass:UINavigationController.class]) return;
    CLCleanerViewController *cleaner = (CLCleanerViewController *)cleanNav.viewControllers.firstObject;
    if (![cleaner isKindOfClass:CLCleanerViewController.class]) return;
    self.selectedIndex = 1;
    [cleaner startShortcutAction:action];
}

@end
