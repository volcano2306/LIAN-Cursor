// Run in a fresh process after the installed application applies its theme.
// Reuse only its WindowServer reader and color decoding for this native audit.
#define main LIANEngineEntryForTest
#include "../src/macos/Engine.m"
#undef main

static NSDictionary *representationsByWidth(NSDictionary *role) {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSData *encoded in role[@"Representations"]) {
        id bitmap = decode(encoded);
        size_t width = CGImageGetWidth((__bridge CGImageRef)bitmap);
        NSNumber *key = @(width);
        if (result[key]) fail(@"Repeated density in registered cursor");
        result[key] = bitmap;
    }
    return result;
}

static NSData *fullImage(id bitmap) {
    CGImageRef image = (__bridge CGImageRef)bitmap;
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    NSMutableData *data = [NSMutableData dataWithLength:w*h*4];
    CGContextRef ctx = canvas(w,h,data.mutableBytes);
    CGContextSetInterpolationQuality(ctx,kCGInterpolationNone);
    CGContextSetBlendMode(ctx,kCGBlendModeCopy);
    CGContextDrawImage(ctx,CGRectMake(0,0,w,h),image);
    CGContextRelease(ctx);
    return data;
}

static NSDictionary *packagedRole(NSDictionary *manifest, NSString *name, NSString *folder) {
    NSDictionary *role=manifest[name];
    if(!role)return nil;
    NSMutableArray *images=[NSMutableArray array];
    for(NSString *path in role[@"Representations"]) {
        NSData *data=[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:path]];
        if(!data)fail([NSString stringWithFormat:@"Missing %@ density file %@",name,path]);
        [images addObject:data];
    }
    NSMutableDictionary *copy=[role mutableCopy]; copy[@"Representations"]=images;
    return copy;
}

static NSUInteger compareRole(NSString *name, NSDictionary *expected, NSDictionary *live) {
    if (!live) fail([NSString stringWithFormat:@"%@ missing from WindowServer",name]);
    for (NSString *key in @[@"PointsWide",@"PointsHigh",@"FrameCount"]) {
        if (![expected[key] isEqual:live[key]]) fail([NSString stringWithFormat:@"%@ %@ expected %@, read %@",name,key,expected[key],live[key]]);
    }
    for (NSString *key in @[@"HotSpotX",@"HotSpotY",@"FrameDuration"]) {
        if (fabs([expected[key] doubleValue]-[live[key] doubleValue])>.001)
            fail([NSString stringWithFormat:@"%@ %@ expected %@, read %@",name,key,expected[key],live[key]]);
    }
    NSDictionary *refs=representationsByWidth(expected), *captured=representationsByWidth(live);
    if (![[NSSet setWithArray:refs.allKeys] isEqual:[NSSet setWithArray:captured.allKeys]])
        fail([NSString stringWithFormat:@"%@ density widths expected %@, read %@",name,refs.allKeys,captured.allKeys]);
    NSUInteger rounded=0;
    for (NSNumber *width in refs) {
        CGImageRef ref=(__bridge CGImageRef)refs[width], actual=(__bridge CGImageRef)captured[width];
        if (CGImageGetHeight(ref)!=CGImageGetHeight(actual)) fail([NSString stringWithFormat:@"%@ at %@ has a truncated frame strip",name,width]);
        NSData *a=fullImage(refs[width]), *b=fullImage(captured[width]);
        const uint8_t *ap=a.bytes, *bp=b.bytes;
        NSUInteger wrong=0; int largest=0;
        for (NSUInteger i=0;i<a.length;i++) {
            int d=abs((int)ap[i]-(int)bp[i]);
            if (d) rounded++;
            if (d>1) wrong++;
            largest=MAX(largest,d);
        }
        if (wrong) fail([NSString stringWithFormat:@"%@ at %@ has %lu channel samples differing by more than 1/255 (maximum %d)",name,width,(unsigned long)wrong,largest]);
    }
    return rounded;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        @try {
            if (argc!=4) return 2;
            NSString *mode=@(argv[1]);
            NSDictionary *state=[NSDictionary dictionaryWithContentsOfFile:@(argv[3])];
            NSDictionary *owned=state[@"owned"];
            if (!owned.count || !arrowPresent(owned)) fail(@"A real applied theme with a backed-up arrow is required");
            BOOL restoring=[mode isEqual:@"restored"];
            if (!restoring && ![mode isEqual:@"themed"])return 2;
            NSDictionary *expected=restoring ? state[@"originals"] : [NSDictionary dictionaryWithContentsOfFile:@(argv[2])][@"Cursors"];
            if (!expected.count)fail(@"No reference artwork");
            connectToDesktop();
            NSString *folder=[@(argv[2]) stringByDeletingLastPathComponent];
            NSUInteger rounded=0, densityFrames=0, animated=0;
            for (NSString *key in ordered(owned)) {
                NSDictionary *ref=restoring ? expected[key] : packagedRole(expected,key,folder);
                NSDictionary *live=readRole(key);
                // macOS versions with a protected beach ball use the drum artwork
                // on the application-busy role. Check the actual selected assignment.
                if (!restoring && [key isEqual:@"com.apple.cursor.4"] && !owned[@"com.apple.coregraphics.Wait"]) {
                    ref=packagedRole(expected,@"com.apple.coregraphics.Wait",folder);
                }
                if (!ref)fail([NSString stringWithFormat:@"%@ has no reference",key]);
                rounded+=compareRole(key,ref,live);
                NSUInteger frames=[ref[@"FrameCount"] unsignedIntegerValue];
                if (frames>1) animated++;
                densityFrames+=[ref[@"Representations"] count]*frames;
            }
            if (!restoring && !animated) fail(@"WindowServer returned no animated application or wait cursor");
            printf("%s: %lu registered roles, %lu density/frame images, %lu channel samples rounded by 1/255\n",
                   argv[1],(unsigned long)owned.count,(unsigned long)densityFrames,(unsigned long)rounded);
            return 0;
        } @catch (NSException *error) {
            fprintf(stderr,"%s\n",error.reason.UTF8String);
            return 1;
        }
    }
}
