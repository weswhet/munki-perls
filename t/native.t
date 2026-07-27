use 5.008006;
use strict;
use warnings;

use Test::More 'no_plan';
use lib 'conditions/lib';
use Foundation;
use MunkiPerls qw(objc_string);
use MunkiPerls::Native qw(
    local_username_for_uuid physical_memory_bytes
);

SKIP: {
    my $has_selector = eval {
        NSProcessInfo->processInfo()->respondsToSelector_(
            'physicalMemory'
        );
    };
    skip 'NSProcessInfo physicalMemory is unavailable', 1
        unless $has_selector;
    my $memory = physical_memory_bytes();
    ok(
        defined($memory) && !ref($memory)
            && "$memory" =~ /\A[0-9]+\z/ && $memory > 0,
        'physical memory is a positive integer'
    );
}

ok(
    !defined(local_username_for_uuid('not-a-uuid')),
    'malformed UUID is rejected without native lookup'
);

SKIP: {
    my $framework =
        '/System/Library/Frameworks/Collaboration.framework';
    skip 'Collaboration.framework is unavailable', 4
        unless -d $framework;

    my $missing = 'FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF';
    ok(
        !defined(local_username_for_uuid($missing)),
        'a nonexistent UUID has no native local username'
    );

    my $authority = CBIdentityAuthority->localIdentityAuthority();
    ok($authority && $$authority, 'local identity authority is available');
    my $identity =
        CBUserIdentity->userIdentityWithPosixUID_authority_(
            $<, $authority
        );
    my $uuid = objc_string($identity->UUIDString());
    is(
        local_username_for_uuid($uuid),
        getpwuid($<),
        'current account UUID resolves to its POSIX username'
    );
    ok(
        !defined(local_username_for_uuid($missing)),
        'repeated lookup reuses the loaded framework state'
    );
}
