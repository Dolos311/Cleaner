//
//  CLHoneycombContributorsViewController.m
//  Cleaner
//
//  Interactive Apple Watch honeycomb-dial contributors menu with Liquid Glass
//  bubbles, distance-based fisheye scaling, inertia pan, and spring focus.
//

#import "CLHoneycombContributorsViewController.h"

@interface CLHoneycombItem : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *handle;
@property (nonatomic, copy) NSString *role;
@property (nonatomic, copy) NSString *symbolName;
@property (nonatomic, strong) UIColor *accentColor;
@property (nonatomic, assign) NSInteger q;
@property (nonatomic, assign) NSInteger r;
@property (nonatomic, assign) CGPoint baseOffset;
@end

@implementation CLHoneycombItem
@end

@interface CLHoneycombNodeView : UIView
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIView *rimView;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) CLHoneycombItem *item;
@property (nonatomic, assign) BOOL selectedNode;
@end

@implementation CLHoneycombNodeView

- (instancetype)initWithItem:(CLHoneycombItem *)item diameter:(CGFloat)diameter
{
    self = [super initWithFrame:CGRectMake(0, 0, diameter, diameter)];
    if (!self) return nil;
    _item = item;

    self.layer.cornerRadius = diameter * 0.5;
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = 0.10;
    self.layer.shadowRadius = 10;
    self.layer.shadowOffset = CGSizeMake(0, 4);

    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
    _blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
    _blurView.frame = self.bounds;
    _blurView.layer.cornerRadius = diameter * 0.5;
    _blurView.clipsToBounds = YES;
    _blurView.userInteractionEnabled = NO;
    [self addSubview:_blurView];

    _rimView = [[UIView alloc] initWithFrame:self.bounds];
    _rimView.layer.cornerRadius = diameter * 0.5;
    _rimView.layer.borderWidth = 1.25;
    _rimView.layer.borderColor = [item.accentColor colorWithAlphaComponent:0.35].CGColor;
    _rimView.backgroundColor = [item.accentColor colorWithAlphaComponent:0.08];
    _rimView.userInteractionEnabled = NO;
    [self addSubview:_rimView];

    _iconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:item.symbolName]];
    _iconView.tintColor = item.accentColor;
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_iconView];

    _titleLabel = [UILabel new];
    _titleLabel.text = item.name;
    _titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    _titleLabel.textColor = UIColor.labelColor;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.adjustsFontSizeToFitWidth = YES;
    _titleLabel.minimumScaleFactor = 0.72;
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_titleLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_iconView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_iconView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor constant:-8],
        [_iconView.widthAnchor constraintEqualToConstant:24],
        [_iconView.heightAnchor constraintEqualToConstant:24],
        [_titleLabel.topAnchor constraintEqualToAnchor:_iconView.bottomAnchor constant:3],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:8],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
    ]];
    return self;
}

- (void)setSelectedNode:(BOOL)selectedNode
{
    _selectedNode = selectedNode;
    _rimView.layer.borderWidth = selectedNode ? 2.2 : 1.25;
    _rimView.layer.borderColor = (selectedNode ? _item.accentColor : [_item.accentColor colorWithAlphaComponent:0.35]).CGColor;
    _rimView.backgroundColor = [_item.accentColor colorWithAlphaComponent:selectedNode ? 0.18 : 0.08];
}

@end

@interface CLHoneycombContributorsViewController ()
@property (nonatomic, strong) UIView *dialStage;
@property (nonatomic, strong) NSArray<CLHoneycombNodeView *> *nodeViews;
@property (nonatomic, strong) UIVisualEffectView *detailCard;
@property (nonatomic, strong) UILabel *detailNameLabel;
@property (nonatomic, strong) UILabel *detailHandleLabel;
@property (nonatomic, strong) UILabel *detailRoleLabel;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, assign) CGPoint panOffset;
@property (nonatomic, assign) CGPoint targetOffset;
@property (nonatomic, assign) CGPoint velocity;
@property (nonatomic, assign) BOOL isDragging;
@property (nonatomic, assign) BOOL bloomed;
@property (nonatomic, weak) CLHoneycombNodeView *focusedNode;
@end

@implementation CLHoneycombContributorsViewController

static CLHoneycombItem *CLMakeContributor(NSString *name, NSString *handle, NSString *role,
                                          NSString *symbol, UIColor *color, NSInteger q, NSInteger r)
{
    CLHoneycombItem *item = [CLHoneycombItem new];
    item.name = name;
    item.handle = handle;
    item.role = role;
    item.symbolName = symbol;
    item.accentColor = color;
    item.q = q;
    item.r = r;
    return item;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"贡献者";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;

    _dialStage = [UIView new];
    _dialStage.translatesAutoresizingMaskIntoConstraints = NO;
    _dialStage.clipsToBounds = YES;
    [self.view addSubview:_dialStage];

    [NSLayoutConstraint activateConstraints:@[
        [_dialStage.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_dialStage.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_dialStage.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [_dialStage.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    NSArray<CLHoneycombItem *> *items = @[
        CLMakeContributor(@"Cleaner", @"GPL-3.0", @"核心重构与集成", @"trash.fill", UIColor.systemBlueColor, 0, 0),
        CLMakeContributor(@"lostfnm", @"@lostfnm", @"hotd0g 沙盒适配", @"flame.fill", UIColor.systemOrangeColor, 1, 0),
        CLMakeContributor(@"Taj C", @"@forcequit", @"worse_query 沙盒", @"lock.open.fill", UIColor.systemGreenColor, 1, -1),
        CLMakeContributor(@"KAMUI", @"@murk-sus", @"fsgetpath 容器枚举", @"square.stack.3d.up.fill", UIColor.systemIndigoColor, 0, -1),
        CLMakeContributor(@"kolbicz", @"WQFiles", @"缓存清理架构", @"sparkles", UIColor.systemTealColor, -1, 0),
        CLMakeContributor(@"tiann", @"KernelSU", @"首页 Miuix 布局", @"house.fill", UIColor.systemMintColor, -1, 1),
        CLMakeContributor(@"huamidev", @"GestaltX", @"图标与原生规范", @"paintbrush.fill", UIColor.systemPurpleColor, 0, 1),
        CLMakeContributor(@"YangJiiii", @"3105", @"fd 遍历与记账", @"doc.text.magnifyingglass", UIColor.systemCyanColor, 1, 1),
        CLMakeContributor(@"Filza / SD Maid", @"Rules", @"自定义规则参考", @"slider.horizontal.3", UIColor.systemPinkColor, -1, -1),
        CLMakeContributor(@"AppIntents", @"Shortcuts", @"无界面后台清理", @"bolt.fill", UIColor.systemYellowColor, 2, -1),
    ];

    CGFloat hexSpacing = 96.0;
    CGFloat nodeDiameter = 82.0;
    NSMutableArray<CLHoneycombNodeView *> *views = [NSMutableArray new];
    for (CLHoneycombItem *item in items) {
        // Pointy-top axial hex -> Cartesian coordinates
        CGFloat x = hexSpacing * (sqrt(3.0) * item.q + sqrt(3.0) * 0.5 * item.r);
        CGFloat y = hexSpacing * (1.5 * item.r);
        item.baseOffset = CGPointMake(x, y);

        CLHoneycombNodeView *node = [[CLHoneycombNodeView alloc] initWithItem:item diameter:nodeDiameter];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleNodeTap:)];
        [node addGestureRecognizer:tap];
        [_dialStage addSubview:node];
        [views addObject:node];
    }
    _nodeViews = views;
    _focusedNode = views.firstObject;
    _focusedNode.selectedNode = YES;

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [_dialStage addGestureRecognizer:pan];

    [self buildDetailCard];
    [self updateDetailForItem:_focusedNode.item];
}

- (void)buildDetailCard
{
    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
    _detailCard = [[UIVisualEffectView alloc] initWithEffect:blur];
    _detailCard.layer.cornerRadius = 22;
    _detailCard.layer.cornerCurve = kCACornerCurveContinuous;
    _detailCard.clipsToBounds = YES;
    _detailCard.layer.borderWidth = 0.5;
    _detailCard.layer.borderColor = [UIColor.separatorColor colorWithAlphaComponent:0.35].CGColor;
    _detailCard.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_detailCard];

    _detailNameLabel = [UILabel new];
    _detailNameLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    _detailNameLabel.textColor = UIColor.labelColor;

    _detailHandleLabel = [UILabel new];
    _detailHandleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    _detailHandleLabel.textColor = UIColor.secondaryLabelColor;

    _detailRoleLabel = [UILabel new];
    _detailRoleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightRegular];
    _detailRoleLabel.textColor = UIColor.secondaryLabelColor;
    _detailRoleLabel.numberOfLines = 1;

    UIStackView *topRow = [[UIStackView alloc] initWithArrangedSubviews:@[_detailNameLabel, _detailHandleLabel]];
    topRow.axis = UILayoutConstraintAxisHorizontal;
    topRow.spacing = 8;
    topRow.alignment = UIStackViewAlignmentFirstBaseline;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[topRow, _detailRoleLabel]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 4;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_detailCard.contentView addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [_detailCard.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:20],
        [_detailCard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-20],
        [_detailCard.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-16],
        [stack.leadingAnchor constraintEqualToAnchor:_detailCard.contentView.leadingAnchor constant:18],
        [stack.trailingAnchor constraintEqualToAnchor:_detailCard.contentView.trailingAnchor constant:-18],
        [stack.topAnchor constraintEqualToAnchor:_detailCard.contentView.topAnchor constant:14],
        [stack.bottomAnchor constraintEqualToAnchor:_detailCard.contentView.bottomAnchor constant:-14],
    ]];
}

- (void)updateDetailForItem:(CLHoneycombItem *)item
{
    if (!item) return;
    _detailNameLabel.text = item.name;
    _detailHandleLabel.text = item.handle;
    _detailRoleLabel.text = item.role;
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    [self startDisplayLink];
    if (!_bloomed) {
        _bloomed = YES;
        for (CLHoneycombNodeView *node in _nodeViews) {
            node.transform = CGAffineTransformMakeScale(0.15, 0.15);
            node.alpha = 0;
        }
        [self layoutHoneycombNodes];
        [UIView animateWithDuration:0.55 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.4
                            options:UIViewAnimationOptionAllowUserInteraction animations:^{
            for (CLHoneycombNodeView *node in self->_nodeViews) {
                node.alpha = 1;
            }
            [self layoutHoneycombNodes];
        } completion:nil];
    }
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [_displayLink invalidate];
    _displayLink = nil;
}

- (void)startDisplayLink
{
    if (_displayLink) return;
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    [_displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (CGPoint)clampedOffset:(CGPoint)offset
{
    CGFloat maxX = 210.0;
    CGFloat maxY = 180.0;
    return CGPointMake(MAX(-maxX, MIN(maxX, offset.x)), MAX(-maxY, MIN(maxY, offset.y)));
}

- (void)tick
{
    if (!_isDragging) {
        if (hypot(_velocity.x, _velocity.y) > 8.0) {
            _targetOffset = [self clampedOffset:CGPointMake(_targetOffset.x + _velocity.x * 0.016,
                                                            _targetOffset.y + _velocity.y * 0.016)];
            _velocity.x *= 0.90;
            _velocity.y *= 0.90;
        } else {
            _velocity = CGPointZero;
        }
        _panOffset.x += (_targetOffset.x - _panOffset.x) * 0.18;
        _panOffset.y += (_targetOffset.y - _panOffset.y) * 0.18;
    }
    [self layoutHoneycombNodes];
}

- (void)layoutHoneycombNodes
{
    CGRect bounds = _dialStage.bounds;
    if (CGRectIsEmpty(bounds)) return;
    CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds) - 36.0);
    CGFloat maxRadius = MIN(bounds.size.width, bounds.size.height) * 0.56;

    CLHoneycombNodeView *closest = nil;
    CGFloat closestDist = CGFLOAT_MAX;

    for (CLHoneycombNodeView *node in _nodeViews) {
        CGFloat x = center.x + node.item.baseOffset.x + _panOffset.x;
        CGFloat y = center.y + node.item.baseOffset.y + _panOffset.y;
        CGFloat dist = hypot(x - center.x, y - center.y);
        if (dist < closestDist) {
            closestDist = dist;
            closest = node;
        }
        // Apple Watch honeycomb fisheye falloff
        CGFloat t = MIN(1.0, dist / MAX(1.0, maxRadius));
        CGFloat scale = 1.16 - 0.68 * pow(t, 1.35);
        scale = MAX(0.42, MIN(1.18, scale));

        // Gentle inward pull near the rim so outer bubbles stay tightly clustered
        CGFloat pull = 1.0 - 0.12 * t * t;
        CGPoint pos = CGPointMake(center.x + (x - center.x) * pull, center.y + (y - center.y) * pull);

        node.center = pos;
        node.transform = CGAffineTransformMakeScale(scale, scale);
        node.alpha = MAX(0.55, 1.0 - 0.45 * t);
    }

    if (closest && closest != _focusedNode && !_isDragging) {
        _focusedNode.selectedNode = NO;
        _focusedNode = closest;
        _focusedNode.selectedNode = YES;
        [self updateDetailForItem:_focusedNode.item];
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan
{
    CGPoint delta = [pan translationInView:_dialStage];
    [pan setTranslation:CGPointZero inView:_dialStage];

    if (pan.state == UIGestureRecognizerStateBegan) {
        _isDragging = YES;
        _velocity = CGPointZero;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        _panOffset = [self clampedOffset:CGPointMake(_panOffset.x + delta.x, _panOffset.y + delta.y)];
        _targetOffset = _panOffset;
        [self layoutHoneycombNodes];
    } else {
        _isDragging = NO;
        _velocity = [pan velocityInView:_dialStage];
    }
}

- (void)handleNodeTap:(UITapGestureRecognizer *)tap
{
    CLHoneycombNodeView *node = (CLHoneycombNodeView *)tap.view;
    if (![node isKindOfClass:CLHoneycombNodeView.class]) return;

    _velocity = CGPointZero;
    _targetOffset = [self clampedOffset:CGPointMake(-node.item.baseOffset.x, -node.item.baseOffset.y)];

    if (_focusedNode != node) {
        _focusedNode.selectedNode = NO;
        _focusedNode = node;
        _focusedNode.selectedNode = YES;
        [self updateDetailForItem:node.item];
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    }
}

@end
