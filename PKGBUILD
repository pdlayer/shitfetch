pkgname=shitfetch
pkgver=0.1.0.r16.gefaa5ba
pkgrel=1
pkgdesc='minimal linux fetch'
arch=('x86_64')
url='https://github.com/pdlayer/shitfetch'
license=('BSD-3-Clause-Clear')
depends=('libdrm')
makedepends=('clang' 'pkgconf')
source=(
	'LICENSE'
	'Makefile'
	'config.mk'
	'sf.c'
	'sf.h'
	'sfansi.c'
	'sfansi.h'
	'sfascii.h'
	'sfcolor.c'
	'sfcolor.h'
	'sfconfig.c'
	'sfconfig.h'
	'sfdetect.c'
	'sfdetect.h'
	'sfdetectdisk.c'
	'sfdetectdisk.h'
	'sfdetectdisplay.c'
	'sfdetectdisplay.h'
	'sfdetectgpu.c'
	'sfdetectgpu.h'
	'sfdetectpkgs.c'
	'sfdetectpkgs.h'
	'sfdetectrpm.c'
	'sfdetectrpm.h'
	'sflogo.c'
	'sfminiascii.h'
	'sfrender.c'
	'sfspin.c'
	'sfspin.h'
	'sfutil.c'
	'sfutil.h'
	'shitfetch.1'
	'shitfetch.5'
	'shitfetch.7'
	'shitfetch.bash'
	'shitfetch.fish'
	'shitfetch.zsh'
)
b2sums=('e788ee96fa6dd09b3c6e1c726a9e53fe8332523f3e7a6fcbdc0e4884ec45e2bb51faaef8e68fda8115c65036bbf9e617cf68012165c1d3d2293ef670d83915c8'
        'b74b320cf784ac484e0330f6fce63a54642817715483354d2494ebde0d1cb2aa758056a1c584511675dd6832b4f5ba04e972fcb9f537eaa6123a9d96beae087a'
        '26352f5f1d8f6a714720d0bc8afbfc8ec561fb7fd5a104eb695b08016be296003768964e946490f23e1f576d3fb8e501ce67b95773225326e1f1b39ea72b1315'
        '2e0a6eadbf8c67aca97cd7aeba3f6aff34f7c73457e468dbd779c2885468648f140dc2e01ee1d0360643e2093e8472ed2a6a2f37c7099e228c5b31e5c77c6797'
        'bb43eb9f9dcf9c73691dbd7047be70fbce284251ba184cae77e27b18a8bf83cbd12a116be26b2b70d91c9179fa0c5f92ef7ce90e47d4d0d83a2f2da89e7ecd91'
        '4b4a1e6e355453f8ab77a9d206eac1acdfdcc00738c9067be0202ad0e15e417290f3652dc09a7e214a11af475a53fe9a1cecf2a589f28c1c69ccc780c49a1f6e'
        'd740ea681cb6f38e289f9e9369744607d5b2e0d36ffa28bacfd42e8eb6ee70fe4715eb741a7f1beff5c4cc9f8525df20bf355fcad7b5c386e684c08e9dcd7dd5'
        '2f21d797ff5f6bb84dfc49cfce4b19fb21a5bdb9f6b719363b4fccb81d1b6817332c61d001abdd06774341d16e55d199f69e82e15c8344d553adff03b8f3fe12'
        'fa37aa61a8d3eebc2faa8412b002015c494303e3d651f239f9c287aba48f0a11b54dd7888f1a4f9ee93bc503b6a7c2db8454ddd051cdd4096d82f7d9cfe5e5c2'
        'aa41228a1b06245c88a1062c6de0f2b0eb02836b5b1ec3b9dc60d6d6fcce6a4ef28dca57ffadb52e98102a6a414744386efeb36279eb0e10e104477c9db4351f'
        '9af4d023dc89eaf611b2fad3dbf7dc651f7a1e227e266f2471c59e1509cda2acbf400a04f78f758c207f5073dc3a3909371225e007cb5d969668e9bc6153fdc4'
        '6ca042f2cc08dc3e957a74ddfd574b83db218a7a0eafe6efcbbc8026f21916501c39945dc52b5546320466775ba0479bf30939eeb1e91a0e3bca75bc4b302ad5'
        'd829dec0d38e63cf56dcf5e0df35b33d8b97fbefb8b403863ad9607d5994fe388b665ea9411e7f68f04f569fc8cf35e955b26a71c2ab6f3fc069ca83a9c4598a'
        '4c4ee3bf666097fb27cc4050f74b1000148f5478a53badf88434fbe666b051faae9f75acd1c16c218364f6f8364360ebba8b545f97ba5ec1ab2bfd2008ba9ef1'
        '7170cf4e2b7e6276306ff3e17931cadfff161e98bf8f5c7117ddaae003513848f4a73b4df8cbfab38d31d03a5f27305bb10d687f6d70963347ab36114ef7468a'
        '60dddadf5da84d970598942686cbff95e10d789523e2b5607eb12a032c65d40ab3beb75efd5263dd9e5fdf334ef1558d34ba749cb76ebce8df2d0b738b4897a4'
        '130f28b85acfd0d9bb050fcdb80be271798ee4c8a404ca78dc526d201fee27d7bffb1060cb04012114099781a619bbfe9de3f8c9bdbfaff2025e0ff0b4cac9e9'
        '49ecdb9658cd350147fdfbd62e23708e6b534495f5b336878d39789a7fd8cc22317e8990f81e64b526a4a9ed835542cdd89a346be4b4c3f74e95efa5161ee82a'
        '3b37b53bdeba0d22bada459be9b3df718a3b63beb0140fcdf38b5b4f051a9a889a2d5bf24a0e13bd0661f533570418b2f1e1fc810eec7b48b54454d38a530284'
        'b01cf8b7f3297cfdce2abe9e5bec230f4e4f454f69911dd239bf2a74273e41beb0453b27cf042dc4ae4e27ed25004205361dd5d9dd37080e9adb8bc2d9404fe2'
        '205e07289d6d0122d5219417c924c543ddf8398c9bc1eb70c1d71fe296f318130d3f9611959e06af6fd637b9ede41ee67834dc2ab5d751aa5949d90df3edc6e8'
        '8b91f013138009c037ea1ebf7c2d0a33563d9b298be34f46f98dc65764fb41975bef71699b821b1607c35e759cd6db52da9086c86718ea928fada90d3543d54b'
        '3fce582981f8d2871659a703232db8a853707301e7a1e95addabf377915404d708304959e29abe36e7c26e0408c25d0dd38a6e0dac9ff9e0393dc729e282daca'
        '5446b910ff77346f4442726e253ee413cf0cb951f69e43224ada31359044b3b4635b9f9cd6eaadc0045f56a46916440f4b5c99096dc64429013e4701e2789a93'
        '536fa0df554870e47347e28ff59e835103241ec5cf78b5df05027acbcc83e6eb220d105cd022b55894fdf06aef236f663150d96692ebed768defb9a03c5ad682'
        '5c9b1d92ad05af5db0ec76f3226c870e43012ed43fc2ad0d179392411211cd473758126c968a89df062c94411af2e74dc6c33bdad4e507b37ce391031f8135c1'
        'bb85d8c0e5e2098e2053cc654a7a8f7166f6fad76f3e246d838e04805ba193a4c96e5a1f35c8228e7dcdc0200eec655abdd83df75ee2eb6897339dbc598d01e4'
        '60823c5f79639280a06ddb3beca48008d0be32a6b55855ea68e58da71f8d857fc19c869b041c0d37342339d65984b8c8dd150f11f53e4cffbe5623f2c1065a52'
        '5b1958597c596243c122d255c1e84b099b7f2e9d4e304a9cb936be464239e4c9c450ae52284cda641e22da92cb41e3c59984ab0a3fd0b0ddcb3987768c586cfe'
        'c629633a6fffd9ae6bb95d26c954259a9d15c165229f80988ebd0223a1dea2c3e11123fdb76349b886eb17c8b7be8788bba4e7696322e59099df18dfa4eb2486'
        '562c9c170649a83bf233609eb3395875462608185711e38c9d102087ccf1b0456426b8ef84d050ab53f2746159f4a7a8aa1b6c256a95bf780cbc803f46464b80'
        '666bfd8e8cfa673e422844c05dfb1883211ae93b0a5c023038882bff6cb294618c7aefe6be8d35826f9a1455a3374f844f36f88e6379c06a13cefbca2687e771'
        '1ab8800755e8e359a5bdcb0a21561dddc79b4ae1fb329a2a845f9da437fbe31a6298ed5cdc8f81c2d5531d31acc129893930b335e627248c190ac1f8ace519fe'
        '1bd5a4465de5a995209a648465cfffff1d2fd431a4220bd95c9831bd0265af511d1876fa205538247fa4f085f0930f9c4b7013f5391b80633ade337004355b83'
        '2ebe8d0585d38490293265e815cb78b889c0a4eabb9a19172a4d71b17f3203c1eb107f2a79040ccd1e49e2bb91e65afa52f9774720ad8ae2a3002a4381331a13'
        'af6597cad8c84513069c266903fea5bc8c97482984a1c0939fa9c57bbfeb845b8a4f6f31cf631cbd625aa174c4ee2ef0be4b1f14551f911d988ffbb60d07c4d5'
        'ee4b2b21d3841c5146bc2d938a1154a65cfbb951b2b1c9083a0ff846c04e1f44936b8f96f855fba31b61bac2ee90edfd79989f12e0c10f4ba275e3bc2d5f880e')

build() {
	cd "$srcdir"
	# Command-line CPPFLAGS overrides the Makefile's /usr/local default, which would
	# otherwise leave the installed binary looking for its ascii directory outside PREFIX.
	make CPPFLAGS="-DSHITFETCH_ASCII_DIR='\"/usr/share/shitfetch/ascii\"'"
}

package() {
	cd "$srcdir"
	make DESTDIR="$pkgdir" PREFIX=/usr install
	install -Dm644 shitfetch.bash "$pkgdir/usr/share/bash-completion/completions/shitfetch"
	install -Dm644 shitfetch.fish "$pkgdir/usr/share/fish/vendor_completions.d/shitfetch.fish"
	install -Dm644 shitfetch.zsh "$pkgdir/usr/share/zsh/site-functions/_shitfetch"
	install -Dm644 LICENSE "$pkgdir/usr/share/licenses/shitfetch/LICENSE"
}
