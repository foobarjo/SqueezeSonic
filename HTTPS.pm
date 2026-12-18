package Plugins::SqueezeSonic::HTTPS;
use base qw(Plugins::SqueezeSonic::ProtocolHandler Slim::Player::Protocols::HTTPS);

use Slim::Utils::Log;
my $log   = logger('plugin.squeezesonic');


sub new {
        my $class  = shift;
        my $args   = shift;

        my $client    = $args->{client};
        my $song      = $args->{song};
        my $streamUrl = $song->streamUrl() || return;

        my $mime = $song->pluginData('mime');

        my $sock = $class->SUPER::new( {
                url     => $streamUrl,
                song    => $song,
                client  => $client,
                bitrate => $song->bitrate(),
        } ) || return;

        ${*$sock}{contentType} = $mime;
        return $sock;
}

# Lyrion asks every remote stream for in-stream ICY titles ("Icy-MetaData: 1"). Here the titles
# come from the API, and Airsonic-Advanced gets stuck on streams asked with that header.
sub requestString {
	my $self    = shift;
	my $request = $self->SUPER::requestString(@_);

	$request =~ s/^(Icy-MetaData:\s*)1/${1}0/mi;
	return $request;
}

sub canDirectStreamSong {
	return 0;
}
1;
