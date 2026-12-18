package Plugins::SqueezeSonic::Settings;

use strict;
use base qw(Slim::Web::Settings);
use Slim::Utils::Prefs;
use Slim::Utils::Log;
use Digest::MD5 qw(md5_hex);
use Plugins::SqueezeSonic::API;


my $log = Slim::Utils::Log->addLogCategory({
	'category'     => 'plugin.squeezesonic',
	'defaultLevel' => 'INFO',
	'description'  => 'SqueezeSonic Settings',
});

my $prefs = preferences('plugin.squeezesonic');

sub name {
	return Slim::Web::HTTP::CSRF->protectName('PLUGIN_SQUEEZESONIC');
}

sub page {
	return Slim::Web::HTTP::CSRF->protectURI('plugins/SqueezeSonic/settings/basic.html');
}

sub prefs {
	return $prefs;
}

sub handler {
	my ($class, $client, $params) = @_;

	if ($params->{'saveSettings'} && $params->{'suburl'}) {
		# an emptied field is to be forgotten; stars stand for the value we have
		for my $name (qw(username password apikey)) {
			next unless defined $params->{$name} && $params->{$name} ne "**********";
			$prefs->set($name, $params->{$name});
		}
		# a new key and no username can only mean logging in with the key
		if ($params->{'apikey'} && $params->{'apikey'} ne "**********" && !$params->{'username'}) {
			$params->{'auth'} = 'apikey';
		}

		if ($params->{'suburl'}) {
			if ($params->{'suburl'} =~ m/^https?/) {
				$prefs->set('suburl', $params->{'suburl'});
			} else {
				$prefs->set('suburl', "http://" . $params->{'suburl'});
			}
		}
		if ($params->{'slists'}) {
			$prefs->set('slists', $params->{'slists'});
		}
		if ($params->{'tlists'}) {
			$prefs->set('tlists', $params->{'tlists'});
		}
		if ($params->{'tmusic'}) {
			$prefs->set('tmusic', $params->{'tmusic'});
		}
		if ($params->{'transcodeBitrate'}) {
			$prefs->set('transcodeBitrate', $params->{'transcodeBitrate'});
		}
		if ($params->{'transcodeFormat'}) {
			$prefs->set('transcodeFormat', $params->{'transcodeFormat'});
		}
		if ($params->{'asize'}) {
			$prefs->set('asize', $params->{'asize'});
		}
 		if ($params->{'auth'}) {
			$prefs->set('auth', $params->{'auth'});
		}
		# an unchecked box is not submitted
		$prefs->set('showTrackNumber', $params->{'showTrackNumber'} ? 1 : 0);
		$prefs->set('showAlbumYear', $params->{'showAlbumYear'} ? 1 : 0);
		# unchecked boxes are not submitted
		$prefs->set('albumsByArtist', $params->{'albumsByArtist'} ? 1 : 0);
		$prefs->set('albumsByName', $params->{'albumsByName'} ? 1 : 0);
	}

	$params->{'prefs'}->{'username'} = $prefs->get('username');
	$params->{'prefs'}->{'password'} = $prefs->get('password') ? "**********" : '';
	$params->{'prefs'}->{'apikey'} = $prefs->get('apikey') ? "**********" : '';
	$params->{'prefs'}->{'suburl'} = $prefs->get('suburl');
	$params->{'prefs'}->{'slists'} = $prefs->get('slists') || '200';
	$params->{'prefs'}->{'tlists'} = $prefs->get('tlists') || '600';
	$params->{'prefs'}->{'tmusic'} = $prefs->get('tmusic') || '3600';
	$params->{'prefs'}->{'transcodeBitrate'} = $prefs->get('transcodeBitrate') || 'raw';
	$params->{'prefs'}->{'transcodeFormat'} = $prefs->get('transcodeFormat') || 'raw';
	$params->{'prefs'}->{'showTrackNumber'} = $prefs->get('showTrackNumber');
	$params->{'prefs'}->{'showAlbumYear'} = $prefs->get('showAlbumYear');
	$params->{'prefs'}->{'albumsByArtist'} = $prefs->get('albumsByArtist') // 1;
	$params->{'prefs'}->{'albumsByName'} = $prefs->get('albumsByName') // 1;
	$params->{'prefs'}->{'asize'} = $prefs->get('asize') || '800';
	$params->{'prefs'}->{'auth'} = $prefs->get('auth') || 'token';

	return $class->SUPER::handler($client, $params);
}

1;

__END__
