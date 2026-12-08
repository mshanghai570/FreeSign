// ZSignwrapper.mm
// Objective-C++ bridge between Swift and the Zsign C++ engine
// Copyright (c) 2026 FreeSign

#import "ZSignwrapper.h"
#import <Foundation/Foundation.h>
#import <Security/Security.h>

#include <string>
#include <vector>
#include <OpenSSL/OpenSSL.h>
#include <ctime>

#include "Zsignwrapper.hpp"

// -----------------------------------------------------------
// ZSignResult implementation
// -----------------------------------------------------------
@implementation ZSignResult

+ (instancetype)resultWithSuccess:(BOOL)success
                     errorMessage:(nullable NSString *)errorMessage
                       outputPath:(nullable NSString *)outputPath
{
    ZSignResult *result = [[ZSignResult alloc] init];
    result.success = success;
    result.errorMessage = errorMessage;
    result.outputPath = outputPath;
    return result;
}

@end

// -----------------------------------------------------------
// Helper: Convert NSError domain/message from C++ string
// -----------------------------------------------------------
static NSString *const kZSignErrorDomain = @"com.freesign.zsign";

static NSError *makeError(NSString *message)
{
    if (!message) {
        message = @"Unknown signing error";
    }
    return [NSError errorWithDomain:kZSignErrorDomain
                               code:-1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSError *makeErrorFromCPP(const std::string &msg)
{
    return makeError([NSString stringWithUTF8String:msg.c_str()]);
}

// -----------------------------------------------------------
// Helper: Get a temporary output path if none provided
// -----------------------------------------------------------
static NSString *outputPathForIPA(NSString *ipaPath, NSString *outputPath)
{
    if (outputPath) {
        return outputPath;
    }
    // Generate a temp path in the app's temporary directory
    NSString *tempDir = NSTemporaryDirectory();
    NSString *inputName = [ipaPath lastPathComponent];
    NSString *baseName = [inputName stringByDeletingPathExtension];
    NSString *signedName = [NSString stringWithFormat:@"%@_signed.ipa", baseName];
    return [tempDir stringByAppendingPathComponent:signedName];
}

// -----------------------------------------------------------
// Helper: Get a temp folder for extraction
// -----------------------------------------------------------
static NSString *tempExtractFolder()
{
    NSString *tempDir = NSTemporaryDirectory();
    NSString *folderName = [NSString stringWithFormat:@"freesign_extract_%llu",
                             (unsigned long long)[[NSDate date] timeIntervalSince1970] * 1000000];
    return [tempDir stringByAppendingPathComponent:folderName];
}

// -----------------------------------------------------------
// ZSignWrapper implementation
// -----------------------------------------------------------
@implementation ZSignWrapper

+ (ZSignResult *)signIPAAtPath:(NSString *)ipaPath
                    certPath:(nullable NSString *)certPath
                    pkeyPath:(nullable NSString *)pkeyPath
                    provPath:(nullable NSString *)provPath
                    password:(nullable NSString *)password
                    bundleId:(nullable NSString *)bundleId
                  bundleName:(nullable NSString *)bundleName
               bundleVersion:(nullable NSString *)bundleVersion
                  outputPath:(nullable NSString *)outputPath
{
    NSString *resolvedOutput = outputPathForIPA(ipaPath, outputPath);

    ZSignWrapperCPP wrapper;
    
    BOOL isAdhoc = (certPath == nil && pkeyPath == nil);
    
    if (!wrapper.InitWithCert(
            certPath ? std::string([certPath UTF8String]) : "",
            pkeyPath ? std::string([pkeyPath UTF8String]) : "",
            provPath ? std::string([provPath UTF8String]) : "",
            password ? std::string([password UTF8String]) : "",
            "",
            isAdhoc,
            true
        ))
    {
        return [ZSignResult resultWithSuccess:NO
                                errorMessage:[NSString stringWithUTF8String:wrapper.GetLastError().c_str()]
                                  outputPath:nil];
    }

    bool success = wrapper.SignIPA(
        std::string([ipaPath UTF8String]),
        std::string([resolvedOutput UTF8String]),
        bundleId ? std::string([bundleId UTF8String]) : "",
        bundleVersion ? std::string([bundleVersion UTF8String]) : "",
        bundleName ? std::string([bundleName UTF8String]) : ""
    );

    return [ZSignResult resultWithSuccess:success ? YES : NO
                             errorMessage:success ? nil : [NSString stringWithUTF8String:wrapper.GetLastError().c_str()]
	                               outputPath:success ? resolvedOutput : nil];
}

+ (ZSignResult *)signIPAWithOptionsAtPath:(NSString *)ipaPath
                                 certPath:(nullable NSString *)certPath
                                 pkeyPath:(nullable NSString *)pkeyPath
                                 provPath:(nullable NSString *)provPath
                           entitlementsPath:(nullable NSString *)entitlementsPath
                                 password:(nullable NSString *)password
                                 bundleId:(nullable NSString *)bundleId
                               bundleName:(nullable NSString *)bundleName
                            bundleVersion:(nullable NSString *)bundleVersion
                               outputPath:(nullable NSString *)outputPath
                               dylibPaths:(NSArray<NSString *> *)dylibPaths
                         removeDylibNames:(NSArray<NSString *> *)removeDylibNames
                                forceSign:(BOOL)forceSign
                               weakInject:(BOOL)weakInject
                         removeExtensions:(BOOL)removeExtensions
                           removeWatchApp:(BOOL)removeWatchApp
                   removeUISupportedDevices:(BOOL)removeUISupportedDevices
                          enableDocuments:(BOOL)enableDocuments
                              minOSVersion:(nullable NSString *)minOSVersion
                                  iconPath:(nullable NSString *)iconPath
                                    adHoc:(BOOL)adHoc
{
    NSString *resolvedOutput = outputPathForIPA(ipaPath, outputPath);
    std::vector<std::string> injectDylibs;
    std::vector<std::string> removeDylibs;

    for (NSString *path in dylibPaths) {
        if (path.length > 0) {
            injectDylibs.emplace_back(path.UTF8String);
        }
    }
    for (NSString *name in removeDylibNames) {
        if (name.length > 0) {
            removeDylibs.emplace_back(name.UTF8String);
        }
    }

    ZSignWrapperCPP wrapper;
    BOOL isAdhoc = adHoc || (certPath == nil && pkeyPath == nil);
    if (!wrapper.InitWithCert(
            certPath ? std::string(certPath.UTF8String) : "",
            pkeyPath ? std::string(pkeyPath.UTF8String) : "",
            provPath ? std::string(provPath.UTF8String) : "",
            password ? std::string(password.UTF8String) : "",
            entitlementsPath ? std::string(entitlementsPath.UTF8String) : "",
            isAdhoc,
            true
        ))
    {
        return [ZSignResult resultWithSuccess:NO
                                errorMessage:[NSString stringWithUTF8String:wrapper.GetLastError().c_str()]
                                  outputPath:nil];
    }

    bool success = wrapper.SignIPA(
        std::string(ipaPath.UTF8String),
        std::string(resolvedOutput.UTF8String),
        bundleId ? std::string(bundleId.UTF8String) : "",
        bundleVersion ? std::string(bundleVersion.UTF8String) : "",
        bundleName ? std::string(bundleName.UTF8String) : "",
        injectDylibs,
        removeDylibs,
        forceSign,
        weakInject,
        removeExtensions,
        removeWatchApp,
        removeUISupportedDevices,
        enableDocuments,
        minOSVersion ? std::string(minOSVersion.UTF8String) : "",
        iconPath ? std::string(iconPath.UTF8String) : ""
    );

    return [ZSignResult resultWithSuccess:success ? YES : NO
                             errorMessage:success ? nil : [NSString stringWithUTF8String:wrapper.GetLastError().c_str()]
                               outputPath:success ? resolvedOutput : nil];
}

+ (BOOL)signAppFolder:(NSString *)appFolderPath
           certPath:(nullable NSString *)certPath
           pkeyPath:(nullable NSString *)pkeyPath
           provPath:(nullable NSString *)provPath
           password:(nullable NSString *)password
           bundleId:(nullable NSString *)bundleId
         bundleName:(nullable NSString *)bundleName
      bundleVersion:(nullable NSString *)bundleVersion
              error:(NSError **)error
{
    ZSignWrapperCPP wrapper;
    
    BOOL isAdhoc = (certPath == nil && pkeyPath == nil);
    
    if (!wrapper.InitWithCert(
            certPath ? std::string([certPath UTF8String]) : "",
            pkeyPath ? std::string([pkeyPath UTF8String]) : "",
            provPath ? std::string([provPath UTF8String]) : "",
            password ? std::string([password UTF8String]) : "",
            "",
            isAdhoc,
            true
        ))
    {
        if (error) {
            *error = makeError([NSString stringWithUTF8String:wrapper.GetLastError().c_str()]);
        }
        return NO;
    }

    bool success = wrapper.SignAppFolder(
        std::string([appFolderPath UTF8String]),
        bundleId ? std::string([bundleId UTF8String]) : "",
        bundleVersion ? std::string([bundleVersion UTF8String]) : "",
        bundleName ? std::string([bundleName UTF8String]) : ""
    );

    if (!success) {
        if (error) {
            *error = makeError([NSString stringWithUTF8String:wrapper.GetLastError().c_str()]);
        }
        return NO;
    }

    return YES;
}

+ (nullable NSString *)extractIPAAtPath:(NSString *)ipaPath
                                  error:(NSError **)error
{
    NSString *extractPath = tempExtractFolder();
    
    // Create the extraction directory
    [[NSFileManager defaultManager] createDirectoryAtPath:extractPath
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    
    if (!ZSignWrapperCPP::ExtractIPA(
            std::string([ipaPath UTF8String]),
            std::string([extractPath UTF8String])))
    {
        if (error) {
            *error = makeError(@"Failed to extract IPA archive.");
        }
        return nil;
    }
    
    return extractPath;
}

+ (BOOL)archivePayloadFolder:(NSString *)payloadFolderPath
                  toIPAAtPath:(NSString *)ipaPath
                       error:(NSError **)error
{
    if (!ZSignWrapperCPP::ArchiveIPA(
            std::string([payloadFolderPath UTF8String]),
            std::string([ipaPath UTF8String])))
    {
        if (error) {
            *error = makeError(@"Failed to archive IPA.");
        }
        return NO;
    }
    return YES;
}

+ (nullable NSDictionary *)certificateInfoFromP12:(NSString *)p12Path
                                         password:(nullable NSString *)password
                                           error:(NSError **)error
{
    // Read the p12 file
    NSData *p12Data = [NSData dataWithContentsOfFile:p12Path];
    if (!p12Data) {
        if (error) {
            *error = makeError(@"Could not read p12 file.");
        }
        return nil;
    }

    // Match the signing engine's PKCS#12 support, including modern AES/PBES2
    // exports and legacy RC2 exports. Import does not require a Keychain identity.
    static dispatch_once_t providersOnce;
    dispatch_once(&providersOnce, ^{
        OSSL_PROVIDER_load(NULL, "default");
        OSSL_PROVIDER_load(NULL, "legacy");
    });
    ERR_clear_error();
    const unsigned char *bytes = (const unsigned char *)p12Data.bytes;
    PKCS12 *archive = d2i_PKCS12(NULL, &bytes, (long)p12Data.length);
    if (!archive) {
        if (error) *error = makeError(@"This file is not a valid P12/PFX certificate archive.");
        return nil;
    }
    EVP_PKEY *key = NULL;
    X509 *cert = NULL;
    STACK_OF(X509) *chain = NULL;
    int parsed = PKCS12_parse(archive, (password ?: @"").UTF8String, &key, &cert, &chain);
    PKCS12_free(archive);
    if (parsed != 1 || !key || !cert || X509_check_private_key(cert, key) != 1) {
        if (key) EVP_PKEY_free(key);
        if (cert) X509_free(cert);
        if (chain) sk_X509_pop_free(chain, X509_free);
        if (error) *error = makeError(@"Could not unlock the P12/PFX. Check the password and ensure the archive includes its matching private key.");
        return nil;
    }

    auto nameField = [cert](int nid) -> NSString * {
        X509_NAME *name = X509_get_subject_name(cert);
        int index = X509_NAME_get_index_by_NID(name, nid, -1);
        if (index < 0) return @"";
        ASN1_STRING *value = X509_NAME_ENTRY_get_data(X509_NAME_get_entry(name, index));
        unsigned char *utf8 = NULL;
        int length = ASN1_STRING_to_UTF8(&utf8, value);
        NSString *text = length >= 0 ? [[NSString alloc] initWithBytes:utf8 length:length encoding:NSUTF8StringEncoding] : nil;
        OPENSSL_free(utf8);
        return text ?: @"";
    };
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    result[@"subject"] = nameField(NID_commonName);
    result[@"commonName"] = nameField(NID_commonName);
    result[@"orgName"] = nameField(NID_organizationName);
    result[@"teamID"] = nameField(NID_organizationalUnitName);
    BIGNUM *serial = ASN1_INTEGER_to_BN(X509_get_serialNumber(cert), NULL);
    char *hex = serial ? BN_bn2hex(serial) : NULL;
    if (hex) result[@"serialNumber"] = [NSString stringWithUTF8String:hex];
    OPENSSL_free(hex);
    BN_free(serial);
    struct tm expiry = {};
    if (ASN1_TIME_to_tm(X509_get0_notAfter(cert), &expiry) == 1) {
        result[@"expirationDate"] = [NSDate dateWithTimeIntervalSince1970:timegm(&expiry)];
    }
    EVP_PKEY_free(key);
    X509_free(cert);
    sk_X509_pop_free(chain, X509_free);
    return [result copy];
}

@end
