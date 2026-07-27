use 5.008006;
use strict;
use warnings;

use Encode qw(encode);
use File::Path qw(mkpath);
use File::Temp qw(tempdir);
use Test::More 'no_plan';
use lib 'conditions/lib';
use MunkiPerls qw(
    foundation_array foundation_dictionary foundation_string write_plist_file
);
use MunkiPerls::Plugins qw(load_plugin);
use Foundation;

sub plugin_function {
    my ($name, $function) = @_;
    my $plugin = load_plugin("conditions/perls/$name.pl");
    my $callback = $plugin->{package}->can($function);
    die "$name does not define $function\n" unless $callback;
    return $callback;
}

my $backtomymac_configured = plugin_function(
    'backtomymac_configured', 'backtomymac_configured'
);
my $crashplan_username = plugin_function(
    'crashplan_username', 'crashplan_username'
);
my $local_user_dirs = plugin_function('local_user_dirs', 'local_user_dirs');
my $mdm_managed_user = plugin_function(
    'mdm_managed_user', 'mdm_managed_user'
);

my $directory = tempdir(CLEANUP => 1);
is($crashplan_username->("$directory/missing"), '', 'missing CrashPlan file returns empty string');

my $identity = "$directory/identity";
open(my $identity_fh, '>', $identity) or die $!;
binmode $identity_fh;
print {$identity_fh} "token=value\n";
print {$identity_fh} "username=" . encode('UTF-8', "J\x{00fc}rgen") . "  \r\n";
print {$identity_fh} "username=second\n";
close $identity_fh;
is($crashplan_username->($identity), "J\x{00fc}rgen", 'first Unicode username is returned with trailing whitespace removed');

open($identity_fh, '>', $identity) or die $!;
print {$identity_fh} " username=indented\nusername=valid\n";
close $identity_fh;
is($crashplan_username->($identity), 'valid', 'only a property beginning with username is accepted');

SKIP: {
    skip 'unreadable file behavior is not meaningful as root', 1 if $> == 0;
    chmod 0000, $identity;
    is($crashplan_username->($identity), '', 'unreadable CrashPlan file returns empty string');
    chmod 0600, $identity;
}

ok($backtomymac_configured->(
    version => '10.14.6',
    probe => sub { return (1, "<dictionary> {\n  key : value\n}\n") },
), 'Back to My Mac key present on Mojave');
ok(!$backtomymac_configured->(
    version => '10.14.6',
    probe => sub { return (1, "No : Setup:/Network/BackToMyMac\n") },
), 'missing Back to My Mac key is false');
ok(!$backtomymac_configured->(
    version => '10.14.6',
    probe => sub { return (1, "unexpected output\n") },
), 'malformed scutil output is false');
ok(!$backtomymac_configured->(
    version => '10.14.6',
    probe => sub { return (0, '') },
), 'failed scutil command is false');
my $called = 0;
ok(!$backtomymac_configured->(
    version => '10.15',
    probe => sub { $called++; return (1, '<dictionary> {') },
), 'Catalina and newer are unconditionally false');
is($called, 0, 'Catalina and newer do not invoke scutil');

my $users = "$directory/Users";
mkpath([
    "$users/alice", "$users/bob", "$users/Shared", "$users/admin",
    "$users/Deleted Users", "$users/.hidden"
], 0, 0777);
is_deeply([$local_user_dirs->($users)], [qw(alice bob)], 'local user directories use native sorted directory traversal');

my $uuid = '12345678-1234-1234-1234-123456789ABC';
my $profile_root = foundation_array();
my $profile = foundation_dictionary();
$profile->setObject_forKey_(foundation_string($uuid), foundation_string('Managed User'));
$profile_root->addObject_($profile);
my $profile_path = "$directory/profile.plist";
write_plist_file($profile_path, $profile_root, 100);
open(my $profile_fh, '<', $profile_path) or die $!;
binmode $profile_fh;
local $/;
my $profile_bytes = <$profile_fh>;
close $profile_fh;

my $directory_calls = 0;
is($mdm_managed_user->(
    profile_output => $profile_bytes,
    identity_lookup => sub { return 'alice' },
    directory_search => sub {
        $directory_calls++;
        return (0, '');
    },
), 'alice', 'native identity lookup avoids dscl');
is($directory_calls, 0, 'directory fallback was not called');

is($mdm_managed_user->(
    profile_output => $profile_bytes,
    identity_lookup => sub { return undef },
    directory_search => sub { return (1, "alice\tGeneratedUID = $uuid\n") },
), 'alice', 'native miss falls back to the directory lookup');
is($mdm_managed_user->(
    profile_output => $profile_bytes,
    identity_lookup => sub { die "injected native failure\n" },
    directory_search => sub { return (1, "alice\tGeneratedUID = $uuid\n") },
), 'alice', 'native exception falls back to the directory lookup');
is($mdm_managed_user->(
    profile_output => $profile_bytes,
    identity_lookup => sub { return undef },
    directory_search => sub { return (0, '') },
), $uuid, 'native miss and failed directory lookup retain the UUID');
is($mdm_managed_user->(
    profile_output => '<not plist>',
    identity_lookup => sub { die "must not be called\n" },
), 'NONE', 'malformed profiler data returns NONE');
is($mdm_managed_user->(
    profile_output => <<'EMPTY_PROFILE',
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><array></array></plist>
EMPTY_PROFILE
    identity_lookup => sub { die "must not be called\n" },
), 'NONE', 'profiler data without a managed UUID returns NONE');
