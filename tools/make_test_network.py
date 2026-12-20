# شبكة تجريبية: طريق سريع شمالاً، مخرج يمين يصعد جسر ثم يتفرع يمين/يسار
N={1:(29.300,47.950),2:(29.310,47.950),3:(29.320,47.950),4:(29.330,47.950),
5:(29.3115,47.9504),6:(29.3130,47.9512),
7:(29.3140,47.9520),8:(29.3145,47.9560),
9:(29.3145,47.9512),10:(29.3160,47.9500),11:(29.3162,47.9440),
12:(29.3145,47.9600),13:(29.3162,47.9400)}
W=[(1,[1,2,3,4],dict(highway='motorway',name='طريق الملك فهد')),
(2,[2,5,6],dict(highway='motorway_link',oneway='yes')),
(3,[6,7,8],dict(highway='motorway_link',oneway='yes',bridge='yes',destination='السالمية')),
(4,[6,9,10,11],dict(highway='motorway_link',oneway='yes',destination='الشويخ')),
(5,[8,12],dict(highway='primary',name='الدائري الرابع')),(6,[11,13],dict(highway='primary',name='الدائري الرابع')),
(7,[12,4],dict(highway='residential')),(8,[13,4],dict(highway='residential')),(9,[4,1],dict(highway='primary',name='عودة',oneway='yes')),
(10,[12,1],dict(highway='residential',name='شارع 10')),(11,[13,1],dict(highway='residential'))]
o=['<osm version="0.6">']
for i,(a,b) in N.items(): o.append(f'<node id="{i}" version="1" lat="{a}" lon="{b}"/>')
o.append('<node id="90" version="1" lat="29.3146" lon="47.961"><tag k="place" v="suburb"/><tag k="name" v="السالمية"/></node>')
for i,n,t in W: o.append(f'<way id="{i}" version="1">'+''.join(f'<nd ref="{x}"/>' for x in n)+''.join(f'<tag k="{k}" v="{v}"/>' for k,v in t.items())+'</way>')
o.append('<relation id="1" version="1"><member type="way" ref="5" role="from"/><member type="node" ref="12" role="via"/><member type="way" ref="7" role="to"/><tag k="type" v="restriction"/><tag k="restriction" v="no_left_turn"/></relation></osm>')
open('mini.osm','w').write('\n'.join(o))
