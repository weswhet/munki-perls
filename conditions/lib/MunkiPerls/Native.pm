package MunkiPerls::Native;

use 5.008006;
use strict;
use warnings;

use Exporter qw(import);
use Scalar::Util qw(blessed);
use Foundation;
use MunkiPerls qw(foundation_string objc_string);

our @EXPORT_OK = qw(
    local_username_for_uuid physical_memory_bytes
);

my $COLLABORATION_STATE = 0;

sub _valid_object {
    my ($object) = @_;
    return blessed($object) && $$object;
}

sub _load_collaboration {
    return 1 if $COLLABORATION_STATE == 1;
    return 0 if $COLLABORATION_STATE == -1;

    my $path = '/System/Library/Frameworks/Collaboration.framework';
    my $loaded = eval {
        die "Collaboration framework unavailable\n" unless -d $path;

        my $bundle = NSBundle->bundleWithPath_(foundation_string($path));
        die "Collaboration bundle unavailable\n"
            unless _valid_object($bundle);
        die "Collaboration framework could not load\n"
            unless $bundle->load();

        # Dynamically loaded classes do not receive generated Perl proxy
        # packages, so connect the required classes to the bridge.
        @CBIdentityAuthority::ISA = ('PerlObjCBridge');
        @CBIdentity::ISA          = ('PerlObjCBridge');
        @CBUserIdentity::ISA      = ('PerlObjCBridge');
        1;
    };

    $COLLABORATION_STATE = $loaded ? 1 : -1;
    return $loaded ? 1 : 0;
}

sub local_username_for_uuid {
    my ($uuid) = @_;
    return unless defined($uuid)
        && $uuid =~ /\A[0-9A-Fa-f]{8}
            (?:-[0-9A-Fa-f]{4}){3}
            -[0-9A-Fa-f]{12}\z/x;
    return unless _load_collaboration();

    my $username;
    my $ok = eval {
        my $authority = CBIdentityAuthority->localIdentityAuthority();
        die "Local identity authority unavailable\n"
            unless _valid_object($authority);

        my $identity =
            CBUserIdentity->identityWithUUIDString_authority_(
                foundation_string($uuid),
                $authority
            );

        if (_valid_object($identity)) {
            $username = objc_string($identity->posixName());
        }
        1;
    };

    return unless $ok;
    return unless defined($username) && length($username);
    return $username;
}

sub physical_memory_bytes {
    my $info = eval { NSProcessInfo->processInfo() };
    return if $@ || !_valid_object($info);

    my $has_selector = eval {
        $info->respondsToSelector_('physicalMemory');
    };
    return unless $has_selector;

    my $bytes = eval {
        $info->physicalMemory();
    };

    return if $@;
    return if !defined($bytes) || ref($bytes);
    return unless "$bytes" =~ /\A[0-9]+\z/;
    return unless $bytes > 0;
    return $bytes;
}

1;
