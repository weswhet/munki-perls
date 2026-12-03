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

my $has_selector = eval {
    NSProcessInfo->processInfo()->respondsToSelector_(
        'physicalMemory'
    );
};
SKIP: {
    skip 'NSProcessInfo physicalMemory is unavailable', 1
        unless $has_selector;
    my $memory = physical_memory_bytes();
    ok(
        defined($memory) && !ref($memory)
            && "$memory" =~ /\A[0-9]+\z/ && $memory > 0,
        'physical memory is a positive integer'
    );
}

SKIP: {
    skip 'NSProcessInfo physicalMemory is available', 1
        if $has_selector;
    is(
        physical_memory_bytes(), undef,
        'missing physicalMemory selector returns undef cleanly'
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

    my ($authority, $identity, $uuid);
    my $fixture_ok = eval {
        $authority = CBIdentityAuthority->localIdentityAuthority();
        die "local identity authority unavailable\n"
            unless $authority && $$authority;
        $identity = CBUserIdentity->userIdentityWithPosixUID_authority_(
            $<, $authority
        );
        die "current local identity unavailable\n"
            unless $identity && $$identity;
        $uuid = objc_string($identity->UUIDString());
        die "current local identity UUID unavailable\n"
            unless defined($uuid) && length($uuid);
        1;
    };
    my $fixture_error = $@;
    ok($fixture_ok, 'current native identity fixture is available');

    SKIP: {
        skip "native identity fixture unavailable: $fixture_error", 2
            unless $fixture_ok;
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
}
