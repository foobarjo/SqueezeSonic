package Plugins::SqueezeSonic::ProtocolHandler;

use strict;
use URI::Escape qw(uri_escape_utf8);
use Scalar::Util qw(blessed);

use Slim::Utils::Log;
use Slim::Utils::Misc;
use Slim::Utils::Prefs;
use Slim::Networking::SimpleAsyncHTTP;
use Slim::Music::Info;

use Plugins::SqueezeSonic::API;

my $log   = logger('plugin.squeezesonic');
my $prefs = preferences('plugin.squeezesonic');

sub scanUrl {
	my ($class, $url, $args) = @_;
	$args->{cb}->( $args->{song}->currentTrack() );
}

sub getFormatForURL {
	my ($class, $url) = @_;
	
	my ($format) = $url =~ m{\.([^.]+)$};

	if ($format =~ /^flac$/) {
		$format =~ s/flac/flc/;
	}
	return $format;
}

sub parseDirectHeaders {
	my $class   = shift;
	my $client  = shift || return;
	my $url     = shift;
	my @headers = @_;
	
	if ( blessed($url) ) {
		$url = $url->url;
	}
	my $length;
	my $duration;
	my $type;

       	foreach my $header (@headers) {

                if ($header =~ /^Content-Type:\s*([^;\n]*)/i) {
                        $type = $1;
                }

                elsif ($header =~ /^Content-Length:\s*(.*)/i) {
                        $length = $1;
                }

                elsif ($header =~ /^X-Content-Duration:\s*(.*)/i) {
                        $duration = $1;
                }
	}
	my $bitrate = ($duration && $length) ? int($length/$duration*8) : undef;

	if ($client) {
		$client->currentPlaylistUpdateTime( Time::HiRes::time() );
		Slim::Control::Request::notifyFromArray( $client, [ 'newmetadata' ] );
	}
	return (undef, $bitrate, 0, undef, $type, $length, undef);
}

# keys being fetched, or that failed in the last minute
my %pending;

# what the server really sends for a song address (format, bitrate in bits/s), found when it is played
my %actual;

sub getMetadataFor {
	my ( $class, $client, $url ) = @_;

	my ($id) = $url =~ m{^sonics?://(.+)$};
	my $track = Plugins::SqueezeSonic::API->cachedSong($id);

	# LMS needs an answer now: fetch in the background and tell it when done
	if (!$track) {
		if (!$pending{$id} || $pending{$id} < time()) {
			$pending{$id} = time() + 60;
			Plugins::SqueezeSonic::API->getSong(sub {
				return unless shift->{id};
				delete $pending{$id};
				if ($client) {
					$client->currentPlaylistUpdateTime( Time::HiRes::time() );
					Slim::Control::Request::notifyFromArray( $client, [ 'newmetadata' ] );
				}
			}, $id);
		}
		return {};
	}

	my ($format) = $url =~ m{\.([^.]+)$};
	my ($bitrate) = $url =~ m{-([^-.]+)\.[^.]+$};
	if ($bitrate eq "raw") {
		$bitrate = $track->{bitRate};
	}
	if (my $sent = $actual{$url}) {
		$format  = $sent->{type} if $sent->{type};
		$bitrate = $sent->{bitrate} / 1000 if $sent->{bitrate};
	}
	my $meta = {
		title    => $track->{title} || $track->{id},
		album    => $track->{album} || '',
		albumId  => $track->{albumId} || '',
		artist   => $track->{artist} || '',
		artistId => $track->{artistId} || '',
		cover    => $track->{image} || '',
		duration => $track->{duration} || 0,
		year     => $track->{year} || 0,
		type     => $format || '',
		bitrate  => $bitrate || '',
	};

	# whether it is displayed depends on the skin and its title format
	$meta->{tracknum} = $track->{track} if $prefs->get('showTrackNumber') && $track->{track};

	$meta->{bitrate} = sprintf("%.0f" . Slim::Utils::Strings::string('KBPS'), $meta->{bitrate});
	return $meta;
}

sub getNextTrack {
	my ($class, $song, $successCb, $errorCb) = @_;
	
	my $url = $song->currentTrack()->url;
	my ($id) = $url =~ m{^sonics?://(.+)$};
	my ($tid) = $url =~ m{^sonics?://(.+)-[^-.]+\.[^.]+$};
	Plugins::SqueezeSonic::API->getSong(sub {
		my $track = shift;
		my $br;
		my $stream;

		# the server does not know this song, or could not be reached
		unless ($track->{suffix}) {
			$log->warn("the server does not know song $id, or could not be reached");
			return $errorCb->('Failed to get next track', 'SqueezeSonic');
		}

		my $auth=Plugins::SqueezeSonic::API->getAuth();

		my ($format) = $url =~ m{\.([^.]+)$};
		my ($bitrate) = $url =~ m{-([^-.]+)\.[^.]+$};

		$tid = $track->{streamId} if $track->{type} eq 'podcast';

		my $subsonic_format = $format;
		$subsonic_format =~ s/^flc$/flac/;

		# "raw" sends the original file, whatever the bitrate limit says
		if ($subsonic_format eq $track->{suffix} && ($bitrate eq "raw" || $track->{bitRate} <= $bitrate)) {
			$subsonic_format = "raw";
		}
		my $transcode = "format=" . $subsonic_format;
		if ($bitrate ne "raw") {
			$transcode = $transcode . "&estimateContentLength=true&maxBitRate=" . $bitrate;
			$br = ($subsonic_format eq "raw" ? $track->{bitRate} : $bitrate)*1000;
		} else {
			$br = $track->{bitRate}*1000;
		}
		$stream = $prefs->get('suburl') . "/rest/stream?id=" . uri_escape_utf8($tid) . "&" . $transcode . "&" . $auth;

		$song->pluginData($format);
		$song->streamUrl($stream);
		$song->duration($track->{duration});
		$song->bitrate($br);

		# Servers do not always send what was asked: no transcoder, no profile for the format (ogg), or
		# a transcoder that answers in its own format. Lyrion chooses its decoder from the type before it
		# opens the stream, and a wrong one plays silence, so ask the server what it will send.
		_probeFormat($stream, sub {
			my ($mime, $type, $length) = @_;
			if ($type && $type ne $format) {
				$log->warn("the server sends $mime for $url, not $format: playing it as $type");
				Slim::Music::Info::setContentType($url, $type);
				# Lyrion keeps the type it first found (from the address) for 5 minutes
				Slim::Schema->clearContentTypeCache($url);
			}
			$song->pluginData(mime => $mime) if $mime;

			# the bitrate shown is the one of the original file, which is wrong when the server transcodes
			# without a limit; when it tells the size of what it sends, work it out from that
			my $real;
			if ($length && $track->{duration}) {
				$real = int($length * 8 / $track->{duration});
				undef $real unless $real >= 8000 && $real <= 5_000_000;
				$song->bitrate($real) if $real;
			}
			%actual = () if scalar keys %actual > 200;
			$actual{$url} = { type => ($type && $type eq 'flc' ? 'flc' : $type) || $format, bitrate => $real };
			$successCb->();
		});
	}, $id);
}

# HEAD request on the stream address: the type and size of what the server will send, or nothing if it cannot tell
sub _probeFormat {
	my ($stream, $cb) = @_;

	Slim::Networking::SimpleAsyncHTTP->new(
		sub {
			my $http = shift;
			my $mime = $http->headers->content_type;
			$mime =~ s/;.*//s if $mime;
			my $type = $mime ? Slim::Music::Info::mimeToType($mime) : undef;
			$type = 'flc' if $type && $type eq 'flac';
			$cb->($mime, $type, $http->headers->content_length);
		},
		sub {
			$log->info("could not find out the format of the stream: " . ($_[1] || ''));
			$cb->();
		},
		{ timeout => 10, cache => 0 },
	# Lyrion adds "Icy-MetaData: 1" to every request; Airsonic-Advanced and Subsonic hang on it
	)->head($stream, 'Icy-MetaData' => 0);
}

sub audioScrobblerSource {
	return 'P';
}

1;
