use 5.008006;
use strict;
use warnings;
use MunkiPerls qw(managed_installs_value objc_string perl_string);

sub client_id {
    my (%options) = @_;
    return objc_string(managed_installs_value('ClientIdentifier', %options));
}

sub perls {
    return { client_id => perl_string(client_id()) };
}
1;
