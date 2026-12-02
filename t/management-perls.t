use 5.008006;
use strict;
use warnings;

use File::Temp qw(tempdir);
use Test::More 'no_plan';
use lib 'conditions/lib';
use Foundation;
use MunkiPerls qw(
    foundation_array foundation_dictionary foundation_string
    managed_install_dir managed_installs_preferences objc_string
    write_plist_file
);
use MunkiPerls::Plugins qw(load_plugin);

sub plugin_function {
    my ($name, $function) = @_;
    my $plugin = load_plugin("conditions/perls/$name.pl");
    my $callback = $plugin->{package}->can($function);
    die "$name does not define $function\n" unless $callback;
    return $callback;
}

sub plist_bytes {
    my ($path) = @_;
    open(my $fh, '<', $path) or die $!;
    binmode $fh;
    local $/;
    my $bytes = <$fh>;
    close $fh;
    return $bytes;
}

my $client_id = plugin_function('client_id', 'client_id');
my $mdm_install = plugin_function('mdm_install', 'mdm_install');

my $domain = foundation_dictionary();
$domain->setObject_forKey_(
    foundation_string('canary'), foundation_string('ClientIdentifier')
);
is($client_id->(preferences => $domain), 'canary', 'client_id reads Munki ClientIdentifier');
is($client_id->(preferences => foundation_dictionary()), '', 'missing ClientIdentifier returns an empty string');

my $install_dir_domain = foundation_dictionary();
$install_dir_domain->setObject_forKey_(
    foundation_string('/Volumes/Data/Managed Installs'),
    foundation_string('ManagedInstallDir')
);
is(
    managed_install_dir(preferences => $install_dir_domain),
    '/Volumes/Data/Managed Installs',
    'managed_install_dir reads a configured ManagedInstallDir'
);
is(
    managed_install_dir(preferences => foundation_dictionary()),
    '/Library/Managed Installs',
    'managed_install_dir falls back to the Munki default'
);

my $standard = NSUserDefaults->standardUserDefaults();
for my $version (qw(10.9 10.15.7 26.1)) {
    my $suite = managed_installs_preferences(version => $version);
    ok($suite && $$suite, "$version gets a ManagedInstalls suite");
    isnt($$suite, $$standard, "$version leaves the standard defaults search list alone");
}
for my $version (qw(10.4.11 10.8.5)) {
    my $suite = managed_installs_preferences(version => $version);
    is($$suite, $$standard, "$version adds ManagedInstalls to the standard defaults");
}

# The suite must see every domain Munki itself reads, not only the running
# user's persistent domain, so compare it with a direct read of the
# any-user file whenever this host has one.
my $system_client_id = '';
my $system_plist = '/Library/Preferences/ManagedInstalls.plist';
if (-r $system_plist) {
    my $data = NSDictionary->dictionaryWithContentsOfFile_(
        foundation_string($system_plist)
    );
    $system_client_id = objc_string(
        $data->objectForKey_(foundation_string('ClientIdentifier'))
    ) if $data && $$data;
}
SKIP: {
    skip 'no ClientIdentifier in /Library/Preferences/ManagedInstalls.plist', 1
        unless length $system_client_id;
    is($client_id->(), $system_client_id, 'client_id reads the any-user ManagedInstalls domain');
}

my $directory = tempdir(CLEANUP => 1);
my $profile_root = foundation_array();

my $non_mdm_profile = foundation_dictionary();
$non_mdm_profile->setObject_forKey_(
    NSDate->dateWithTimeIntervalSince1970_(1000),
    foundation_string('profileInstallDate')
);
$non_mdm_profile->setObject_forKey_(
    foundation_string('com.apple.wifi.managed'),
    foundation_string('PayloadType')
);
$profile_root->addObject_($non_mdm_profile);

my $mdm_profile = foundation_dictionary();
$mdm_profile->setObject_forKey_(
    NSDate->dateWithTimeIntervalSince1970_(3600),
    foundation_string('profileInstallDate')
);
my $payloads = foundation_array();
my $mdm_payload = foundation_dictionary();
$mdm_payload->setObject_forKey_(
    foundation_string('com.apple.mdm'),
    foundation_string('PayloadType')
);
$payloads->addObject_($mdm_payload);
$mdm_profile->setObject_forKey_($payloads, foundation_string('_items'));
$profile_root->addObject_($mdm_profile);

my $profile_path = "$directory/profiles.plist";
ok(write_plist_file($profile_path, $profile_root, 100), 'writes MDM profile fixture');

my ($install_date, $hours_since_install) = $mdm_install->(
    profile_output => plist_bytes($profile_path),
    now => 3600 + 25 * 3600 + 1,
);
is($install_date, '1970-01-01T01:00:00Z', 'MDM install date is formatted in UTC');
is($hours_since_install, 25, 'MDM hours since install is floored to whole hours');

($install_date, $hours_since_install) = $mdm_install->(
    profile_output => plist_bytes($profile_path),
    now => 0,
);
is($hours_since_install, 0, 'future MDM install dates do not return negative hours');

($install_date, $hours_since_install) = $mdm_install->(
    profile_output => '<not plist>',
);
is($install_date, '', 'malformed profile output returns an empty MDM install date');
is($hours_since_install, 0, 'malformed profile output returns zero MDM install hours');

my $offset_root = foundation_array();
my $offset_profile = foundation_dictionary();
$offset_profile->setObject_forKey_(
    foundation_string('1970-01-01 02:00:00 +0200'),
    foundation_string('profileInstallDate')
);
my $offset_payloads = foundation_array();
$offset_payloads->addObject_($mdm_payload);
$offset_profile->setObject_forKey_($offset_payloads, foundation_string('_items'));
$offset_root->addObject_($offset_profile);
my $offset_path = "$directory/offset-profiles.plist";
ok(write_plist_file($offset_path, $offset_root, 100), 'writes offset-date MDM profile fixture');

($install_date, $hours_since_install) = $mdm_install->(
    profile_output => plist_bytes($offset_path),
    now => 3600,
);
is($install_date, '1970-01-01T00:00:00Z', 'string MDM install dates honor timezone offsets');

# Shaped like `system_profiler -xml SPConfigurationProfileDataType` on
# current macOS: payloads are named by _name and the install date is
# localized text with the canonical date in parentheses. The space before
# AM/PM is U+202F NARROW NO-BREAK SPACE.
my $nnbsp = "\xe2\x80\xaf";
sub system_profiler_profile {
    my ($name, $date, @payloads) = @_;
    my $items = join '', map {
        "<dict><key>_name</key><string>$_</string></dict>"
    } @payloads;
    return "<dict><key>_name</key><string>$name</string>"
        . "<key>spconfigprofile_install_date</key><string>$date</string>"
        . "<key>_items</key><array>$items</array></dict>";
}
my $system_profiler_output = '<?xml version="1.0" encoding="UTF-8"?>'
    . '<plist version="1.0"><array><dict>'
    . '<key>_dataType</key><string>SPConfigurationProfileDataType</string>'
    . '<key>_items</key><array>'
    . '<dict><key>_name</key><string>User (501) Configuration Profiles</string><key>_items</key><array>'
    . system_profiler_profile(
        'User Settings',
        "Wednesday, November 11, 2026 at 9:43:42${nnbsp}PM Pacific Standard Time (2026-11-12 05:43:42 +0000)",
        'com.apple.familycontrols.contentfilter',
    )
    . '</array></dict>'
    . '<dict><key>_name</key><string>spconfigprofile_section_deviceconfigprofiles</string><key>_items</key><array>'
    . system_profiler_profile(
        'Office Wi-Fi',
        "Wednesday, February 11, 2026 at 3:55:07${nnbsp}PM Pacific Standard Time (2026-02-11 23:55:07 +0000)",
        'com.apple.wifi.managed',
    )
    . system_profiler_profile(
        'MDM Enrollment',
        "Tuesday, August 18, 2026 at 9:58:08${nnbsp}AM Pacific Daylight Time (2026-08-18 16:58:08 +0000)",
        'com.apple.security.scep', 'com.apple.mdm',
    )
    . '</array></dict>'
    . '</array></dict></array></plist>';

($install_date, $hours_since_install) = $mdm_install->(
    profile_output => $system_profiler_output,
    now => 1787072288 + 2524 * 3600,
);
is($install_date, '2026-08-18T16:58:08Z', 'system_profiler MDM profile install date is found');
is($hours_since_install, 2524, 'system_profiler MDM profile install age is counted');
