using UnityEngine;

namespace BladeRift.SF4
{
    // Front guard on the Wu display skeleton. Humerus orientation is in the
    // right-facing combat plane, elbow and wrist in bone-local space. The
    // grip socket and finger curls always come from the bound character.
    // The knots are fitted against shoulder, head and blade samples at 60 Hz.
    // Retain each individual tick around contact to preserve the cutting edge.
    internal static class SF4WuSwordForm
    {
        internal readonly struct Pose
        {
            internal readonly int age;
            internal readonly Quaternion arm, elbow, wrist;
            internal Pose(int tick, Quaternion upper, Quaternion fore, Quaternion hand)
            {
                age=tick; arm=upper; elbow=fore; wrist=hand;
            }
            internal Pose Blend(Pose next, float t) => new Pose(age,
                Quaternion.Slerp(arm,next.arm,t),Quaternion.Slerp(elbow,next.elbow,t),
                Quaternion.Slerp(wrist,next.wrist,t));
        }

        // Small local changes at the shoulder and elbow distinguish the
        // committed and yielding preparations. The wrist and grip are
        // rigid together. Ease back before the light cut goes live at 10.
        internal static Pose ShowLine(Pose cut, int age, float pressure)
        {
            float envelope = age switch
            {
                2 => .25f,
                3 => .74f,
                4 or 5 or 6 => 1f,
                7 => .91f,
                8 => .58f,
                9 => .185f,
                _ => 0f
            };
            float u = envelope * pressure;
            if (u == 0f) return cut;
            var lead = Quaternion.AngleAxis(2.74f * u, new Vector3(-1.7f, 1f, 1.9f));
            var bend = Quaternion.AngleAxis(-8.5f * u, new Vector3(.925f, 0f, -.38f));
            var roll = Quaternion.AngleAxis(2.5f * u, Vector3.up);
            return new Pose(cut.age, cut.arm * lead, bend * cut.elbow * roll, cut.wrist);
        }

        static readonly Pose[] ready =
        {
            new Pose(0, new Quaternion(-0.141959f,0.865781f,0.479018f,0.028504f), new Quaternion(0.429494f,0.233293f,-0.055274f,0.870663f), new Quaternion(-0.103433f,0.524357f,0.192086f,0.823076f)),
        };
        // The attack tracks end at ready. Only the grounded stance lets the
        // elbow hang below the pauldron, then fold under the hilt on the catch.
        // Rest turns the elbow with the grip. Limit palm roll around the
        // forearm without counter-rotating the blade in the hand.
        static readonly Pose relaxed = new Pose(0, new Quaternion(-0.21117550f,0.89979381f,0.35825807f,-0.13201201f),
            new Quaternion(0.24006442f,0.26388679f,-0.02827162f,0.93377382f),
            new Quaternion(-0.15624060f,0.33209526f,0.10958569f,0.92373838f));
        static readonly Pose guard = new Pose(0, new Quaternion(-0.3135614f,0.8633647f,0.0816084f,-0.3868084f),
            new Quaternion(0.5192841f,0.0706025f,-0.1637774f,0.8357849f),
            new Quaternion(-0.1855607f,0.2073302f,0.0543035f,0.9589747f));
        // Short advancing cut. Solve in the same facing space as the
        // step clip. Keep the elbow folded through the lift, extend into
        // contact on age 10 and finish edge-first through age 15.
        static readonly Pose[] stepJab =
        {
            new Pose(0, new Quaternion(-0.30907443f,0.86294013f,0.34879546f,0.19531783f), new Quaternion(0.31658897f,0.24534298f,-0.04067633f,0.91538171f), new Quaternion(-0.18960492f,0.67684261f,0.13666718f,0.69803734f)),
            new Pose(1, new Quaternion(-0.33637426f,0.89103078f,0.29724395f,0.06754660f), new Quaternion(0.37261634f,0.23990561f,-0.04788879f,0.89515866f), new Quaternion(-0.21320883f,0.57567139f,0.09557895f,0.78358734f)),
            new Pose(2, new Quaternion(-0.34221179f,0.89653482f,0.28113972f,0.00876731f), new Quaternion(0.44983384f,0.23070355f,-0.05787326f,0.86085775f), new Quaternion(-0.22383168f,0.51561207f,0.06691383f,0.82435800f)),
            new Pose(3, new Quaternion(-0.34520649f,0.89617889f,0.27847279f,-0.01219751f), new Quaternion(0.51672662f,0.22094489f,-0.06648469f,0.82447361f), new Quaternion(-0.22849960f,0.48015041f,0.04850496f,0.84551215f)),
            new Pose(4, new Quaternion(-0.35334124f,0.89207457f,0.28151989f,-0.00997420f), new Quaternion(0.56999775f,0.21182095f,-0.07334675f,0.79047752f), new Quaternion(-0.23126516f,0.46394157f,0.03259437f,0.85452458f)),
            new Pose(5, new Quaternion(-0.37218734f,0.88161726f,0.28954182f,0.01982719f), new Quaternion(0.59955903f,0.20427552f,-0.07863539f,0.76981619f), new Quaternion(-0.23241385f,0.48489124f,0.02262437f,0.84282408f)),
            new Pose(6, new Quaternion(-0.42101593f,0.86086618f,0.27579966f,0.07476338f), new Quaternion(0.54550028f,0.20064378f,-0.08071072f,0.80972668f), new Quaternion(-0.22440679f,0.55773508f,0.06455308f,0.79649612f)),
            new Pose(7, new Quaternion(-0.45775402f,0.83438768f,0.25887870f,0.16504626f), new Quaternion(0.47267151f,0.22754254f,-0.06082784f,0.84917961f), new Quaternion(-0.21047865f,0.61688073f,0.10121100f,0.75160710f)),
            new Pose(8, new Quaternion(-0.48135384f,0.78381214f,0.26166418f,0.29235059f), new Quaternion(0.40262808f,0.23657722f,-0.05179614f,0.88274515f), new Quaternion(-0.18118513f,0.71166813f,0.14756649f,0.66251382f)),
            new Pose(9, new Quaternion(-0.48615423f,0.70520117f,0.27295024f,0.43799946f), new Quaternion(0.37785962f,0.23939006f,-0.04858972f,0.89305854f), new Quaternion(-0.14282484f,0.80341824f,0.18518850f,0.54756316f)),
            new Pose(10, new Quaternion(-0.48036414f,0.61269865f,0.33106858f,0.53314562f), new Quaternion(0.41105159f,0.23567491f,-0.05283938f,0.87903466f), new Quaternion(-0.11687060f,0.87419139f,0.20278875f,0.42544963f)),
            // Share the last few degrees with the forearm to clear the cuff.
            // Inverse rotation at the wrist preserves the grip orientation.
            new Pose(11, new Quaternion(-0.47350314f,0.55010022f,0.36873807f,0.58070368f), new Quaternion(0.46924133f,0.23266640f,-0.05781049f,0.84990404f), new Quaternion(-0.09866580f,0.90333723f,0.21236383f,0.35937238f)),
            new Pose(12, new Quaternion(-0.45947484f,0.49765234f,0.36325067f,0.63974524f), new Quaternion(0.49815842f,0.24160089f,-0.05343951f,0.83103033f), new Quaternion(-0.09104064f,0.90791221f,0.21579046f,0.34762264f)),
            new Pose(13, new Quaternion(-0.43710896f,0.44625274f,0.37968435f,0.68237383f), new Quaternion(0.50683622f,0.24890707f,-0.04900698f,0.82386930f), new Quaternion(-0.09348228f,0.90620882f,0.21471321f,0.35205807f)),
            new Pose(14, new Quaternion(-0.41730144f,0.41815793f,0.40162226f,0.69978783f), new Quaternion(0.51352981f,0.23759651f,-0.05599678f,0.82261740f), new Quaternion(-0.09946596f,0.90174839f,0.21194420f,0.36336761f)),
            new Pose(15, new Quaternion(-0.40703145f,0.41478940f,0.43025066f,0.69076734f), new Quaternion(0.54267392f,0.22142851f,-0.06661885f,0.80748768f), new Quaternion(-0.10912129f,0.89009887f,0.20711294f,0.39105087f)),
            new Pose(16, new Quaternion(-0.39789296f,0.41114575f,0.47050387f,0.67176370f), new Quaternion(0.55162381f,0.21522319f,-0.07090358f,0.80272214f), new Quaternion(-0.12041881f,0.87288051f,0.20070327f,0.42813214f)),
            new Pose(17, new Quaternion(-0.37830957f,0.44444503f,0.48932600f,0.64800505f), new Quaternion(0.53731205f,0.21767380f,-0.06906627f,0.81187667f), new Quaternion(-0.12533834f,0.86268880f,0.19760700f,0.44834117f)),
            new Pose(18, new Quaternion(-0.35795201f,0.48756974f,0.49548615f,0.62340965f), new Quaternion(0.51532572f,0.22126919f,-0.06623886f,0.82528284f), new Quaternion(-0.12561359f,0.86059126f,0.19738493f,0.45237495f)),
            new Pose(19, new Quaternion(-0.33916912f,0.54039576f,0.48468251f,0.59834738f), new Quaternion(0.47892665f,0.22677498f,-0.06150483f,0.84582476f), new Quaternion(-0.13046195f,0.85442666f,0.19415301f,0.46393898f)),
            new Pose(20, new Quaternion(-0.32489086f,0.60348704f,0.46197377f,0.56287616f), new Quaternion(0.43237329f,0.23305668f,-0.05552620f,0.86928405f), new Quaternion(-0.13993986f,0.84206737f,0.18737439f,0.48603520f)),
            new Pose(22, new Quaternion(-0.31731541f,0.68827235f,0.43073042f,0.48996266f), new Quaternion(0.39956119f,0.23700285f,-0.05117375f,0.88405981f), new Quaternion(-0.15509433f,0.81780552f,0.17499101f,0.52584981f)),
            new Pose(24, new Quaternion(-0.31024050f,0.73757363f,0.40571475f,0.44173693f), new Quaternion(0.37917800f,0.23926138f,-0.04875370f,0.89252513f), new Quaternion(-0.16467614f,0.80036313f,0.16597252f,0.55204506f)),
            new Pose(26, new Quaternion(-0.30348394f,0.77461313f,0.38382406f,0.40068826f), new Quaternion(0.35932186f,0.24133061f,-0.04620431f,0.90028468f), new Quaternion(-0.17370449f,0.77935266f,0.15646260f,0.58133952f)),
            new Pose(28, new Quaternion(-0.29669872f,0.80519682f,0.36175005f,0.36436912f), new Quaternion(0.33172357f,0.24399788f,-0.04266010f,0.91027722f), new Quaternion(-0.18000644f,0.75635187f,0.14914620f,0.61097049f)),
            new Pose(30, new Quaternion(-0.29136782f,0.83190934f,0.33913424f,0.32866337f), new Quaternion(0.30215031f,0.24659086f,-0.03886046f,0.91999348f), new Quaternion(-0.18491124f,0.73220581f,0.14300163f,0.63971323f)),
            new Pose(32, new Quaternion(-0.29143180f,0.85277822f,0.33472930f,0.27530546f), new Quaternion(0.31524773f,0.24545783f,-0.04054956f,0.91581933f), new Quaternion(-0.19228114f,0.70145261f,0.13292081f,0.67329359f)),
            new Pose(34, new Quaternion(-0.29068857f,0.86993512f,0.33177539f,0.22054056f), new Quaternion(0.33410352f,0.24373989f,-0.04297978f,0.90946052f), new Quaternion(-0.20041512f,0.66987175f,0.12026134f,0.70472891f)),
            new Pose(35, new Quaternion(-0.28925702f,0.87841178f,0.32702764f,0.19436057f), new Quaternion(0.33867941f,0.24330304f,-0.04357090f,0.90785542f), new Quaternion(-0.20493396f,0.65367743f,0.11233160f,0.71978434f)),
        };
        // Only the buffered step cut runs this track. Carry the grip
        // outside the far sleeve before the chest turns, keeping the elbow
        // flexed. The first key is a reach target from the actual last grip.
        static readonly Pose[] passSleeve =
        {
            new Pose(0, new Quaternion(-0.40929630f,0.56315957f,0.52187721f,0.49292191f), new Quaternion(0.48962427f,0.17885263f,-0.08823498f,0.84881941f), new Quaternion(-0.16914442f,0.76768241f,0.19254855f,0.58734907f)),
            new Pose(1, new Quaternion(-0.44081520f,0.65897001f,0.48338848f,0.37118198f), new Quaternion(0.41808455f,0.15958892f,-0.08889877f,0.88985038f), new Quaternion(-0.20167419f,0.67221792f,0.17691384f,0.69003774f)),
            new Pose(2, new Quaternion(-0.44489359f,0.76883270f,0.40582832f,0.21510310f), new Quaternion(0.37959679f,0.14102148f,-0.09447906f,0.90944649f), new Quaternion(-0.23858779f,0.54365086f,0.10641733f,0.79761831f)),
            new Pose(3, new Quaternion(-0.39803008f,0.85614231f,0.32544023f,0.05177895f), new Quaternion(0.37462782f,0.11727508f,-0.11227881f,0.91284940f), new Quaternion(-0.25798984f,0.40064173f,0.02103309f,0.87891129f)),
            new Pose(4, new Quaternion(-0.40854674f,0.88456354f,0.20397406f,-0.09503420f), new Quaternion(0.26851556f,0.07448695f,-0.10194372f,0.95496522f), new Quaternion(-0.23688732f,0.25361918f,-0.08545136f,0.93394848f)),
            new Pose(5, new Quaternion(-0.40932730f,0.86746262f,0.11223861f,-0.25954241f), new Quaternion(0.22114134f,0.02834402f,-0.09739388f,0.96995235f), new Quaternion(-0.17876558f,0.10534483f,-0.18728649f,0.96014015f)),
            new Pose(6, new Quaternion(-0.38127805f,0.82825844f,0.06648950f,-0.40520876f), new Quaternion(0.24978004f,-0.00947941f,-0.11401634f,0.96151981f), new Quaternion(-0.12324101f,-0.02913542f,-0.22782032f,0.96543290f)),
            new Pose(7, new Quaternion(-0.34718688f,0.79184247f,0.08272143f,-0.49558445f), new Quaternion(0.32629233f,-0.02517834f,-0.14444421f,0.93382827f), new Quaternion(-0.09978865f,-0.11792932f,-0.19028340f,0.96949839f)),
            new Pose(8, new Quaternion(0.32258726f,-0.76854895f,-0.10870154f,0.54171390f), new Quaternion(0.38082840f,-0.03779126f,-0.17561208f,0.90702919f), new Quaternion(-0.10448680f,-0.16642390f,-0.10940563f,0.97437980f)),
            new Pose(9, new Quaternion(0.31329032f,-0.75405362f,-0.09298921f,0.56974146f), new Quaternion(0.34858238f,-0.07210300f,-0.17627847f,0.91772402f), new Quaternion(-0.09194497f,-0.19321686f,-0.04982582f,0.97556689f)),
            new Pose(10, new Quaternion(0.31544162f,-0.73551358f,-0.05615821f,0.59696115f), new Quaternion(0.27005505f,-0.12347282f,-0.15465269f,0.94228832f), new Quaternion(-0.06984045f,-0.20652059f,-0.03389838f,0.97535760f)),
            new Pose(11, new Quaternion(-0.29577734f,0.72681409f,0.04610824f,-0.61816752f), new Quaternion(0.25262564f,-0.17057557f,-0.16177322f,0.93857002f), new Quaternion(-0.09506162f,-0.19869158f,-0.01293314f,0.97535516f)),
            new Pose(12, new Quaternion(-0.28222866f,0.71681626f,0.03703873f,-0.63651360f), new Quaternion(0.21891225f,-0.21906790f,-0.15603168f,0.93794499f), new Quaternion(-0.11418669f,-0.17840966f,-0.02017735f,0.97709993f)),
            new Pose(13, new Quaternion(-0.30556850f,0.69250739f,0.00927704f,-0.65343351f), new Quaternion(0.19709937f,-0.22561062f,-0.14205880f,0.94343573f), new Quaternion(-0.12374529f,-0.22053688f,-0.08375986f,0.96386455f)),
            new Pose(14, new Quaternion(-0.28464160f,0.71333729f,0.04749536f,-0.63864956f), new Quaternion(0.26696939f,-0.18566976f,-0.17762857f,0.92881762f), new Quaternion(-0.15621302f,-0.22315035f,-0.07841991f,0.95898474f)),
            new Pose(15, new Quaternion(-0.23966514f,0.75003900f,0.11881080f,-0.60488521f), new Quaternion(0.38084340f,-0.13881316f,-0.23113062f,0.88445907f), new Quaternion(-0.20936483f,-0.19789950f,-0.02999515f,0.95713241f)),
        };

        internal static Pose LinkStepCut(Pose from, int age)
        {
            if (age <= 0) return from.Blend(passSleeve[0], .8f);
            return age < passSleeve.Length ? passSleeve[age] : Sample(MoveId.Cross, age, 0f, 0f, 0f);
        }

        static readonly Pose[] jab =
        {
            // Let the shoulder lead before extending the elbow.
            new Pose(0, new Quaternion(-0.18736030f,0.89351080f,0.40729629f,-0.02538312f), new Quaternion(0.39700146f,0.23435227f,-0.05232682f,0.88585030f), new Quaternion(-0.13575324f,0.49141782f,0.17257113f,0.84279226f)),
            new Pose(1, new Quaternion(-0.21726572f,0.91462339f,0.33196126f,-0.07785483f), new Quaternion(0.40274060f,0.24151380f,-0.04948414f,0.88148875f), new Quaternion(-0.12527608f,0.42856086f,0.14166567f,0.88350004f)),
            new Pose(2, new Quaternion(-0.23250735f,0.92230058f,0.29000479f,-0.10582623f), new Quaternion(0.40581237f,0.24535892f,-0.04795117f,0.87909954f), new Quaternion(-0.11928358f,0.39350274f,0.12461929f,0.90299338f)),
            new Pose(3, new Quaternion(-0.23533610f,0.92597848f,0.27204946f,-0.11476002f), new Quaternion(0.40117799f,0.24268897f,-0.04888469f,0.88191188f), new Quaternion(-0.07468693f,0.38315777f,0.10518018f,0.91463059f)),
            new Pose(4, new Quaternion(-0.23101376f,0.92181934f,0.29408186f,-0.10196862f), new Quaternion(0.38743209f,0.23594053f,-0.05087950f,0.88974138f), new Quaternion(-0.00605106f,0.41052427f,0.09159982f,0.90721700f)),
            new Pose(5, new Quaternion(-0.24098362f,0.90143708f,0.35439585f,-0.06116910f), new Quaternion(0.35825026f,0.24147359f,-0.04605268f,0.90068108f), new Quaternion(0.05139074f,0.47757398f,0.08857789f,0.87260303f)),
            new Pose(6, new Quaternion(-0.28339174f,0.86369506f,0.41648436f,-0.01614746f), new Quaternion(0.30875867f,0.25650230f,-0.03614313f,0.91518759f), new Quaternion(0.04378237f,0.55458877f,0.12199906f,0.82196753f)),
            new Pose(7, new Quaternion(-0.33533350f,0.84072696f,0.42508468f,0.00571272f), new Quaternion(0.25764655f,0.26065972f,-0.03015337f,0.92992771f), new Quaternion(-0.02636903f,0.58648519f,0.17163158f,0.79112730f)),
            new Pose(8, new Quaternion(-0.34341098f,0.84162072f,0.41667028f,0.01137276f), new Quaternion(0.22227584f,0.26220138f,-0.02621770f,0.93869938f), new Quaternion(-0.08827509f,0.58206629f,0.20341051f,0.78232379f)),
            new Pose(9, new Quaternion(-0.303924f,0.853664f,0.422736f,0.013519f), new Quaternion(0.212135f,0.265696f,-0.024364f,0.940112f), new Quaternion(-0.124262f,0.576355f,0.218588f,0.777556f)),
            new Pose(10, new Quaternion(-0.210815f,0.885197f,0.414673f,0.00547f), new Quaternion(0.216571f,0.263663f,-0.025286f,0.939649f), new Quaternion(-0.126848f,0.580656f,0.197388f,0.779607f)),
            new Pose(11, new Quaternion(-0.149846f,0.905178f,0.396735f,0.028297f), new Quaternion(0.255895f,0.253867f,-0.031873f,0.93223f), new Quaternion(-0.124771f,0.57605f,0.188929f,0.785433f)),
            new Pose(12, new Quaternion(-0.128305f,0.897144f,0.409573f,0.104503f), new Quaternion(0.311579f,0.25809f,-0.03584f,0.913796f), new Quaternion(-0.123743f,0.577995f,0.205175f,0.780072f)),
            new Pose(13, new Quaternion(-0.121374f,0.885339f,0.411068f,0.180187f), new Quaternion(0.367807f,0.251883f,-0.04256f,0.894126f), new Quaternion(-0.118452f,0.57243f,0.212568f,0.783012f)),
            new Pose(14, new Quaternion(-0.118319f,0.880948f,0.393147f,0.2353f), new Quaternion(0.40278f,0.244468f,-0.048172f,0.880729f), new Quaternion(-0.114592f,0.563297f,0.210818f,0.790645f)),
            new Pose(15, new Quaternion(-0.119374f,0.871474f,0.378322f,0.288365f), new Quaternion(0.434876f,0.239169f,-0.052654f,0.866549f), new Quaternion(-0.109846f,0.555739f,0.207226f,0.797587f)),
            new Pose(16, new Quaternion(-0.131413f,0.870617f,0.357719f,0.311116f), new Quaternion(0.427645f,0.236379f,-0.053623f,0.870844f), new Quaternion(-0.107285f,0.5454f,0.20561f,0.805452f)),
            new Pose(17, new Quaternion(-0.142836f,0.8686f,0.340149f,0.330803f), new Quaternion(0.417731f,0.235813f,-0.053245f,0.875818f), new Quaternion(-0.104581f,0.537231f,0.203188f,0.811887f)),
            new Pose(18, new Quaternion(-0.153324f,0.865928f,0.324669f,0.348211f), new Quaternion(0.405724f,0.236842f,-0.051903f,0.881249f), new Quaternion(-0.101993f,0.53068f,0.200427f,0.817194f)),
            new Pose(19, new Quaternion(-0.16352f,0.865903f,0.306197f,0.360162f), new Quaternion(0.384734f,0.238041f,-0.049683f,0.89042f), new Quaternion(-0.099585f,0.523933f,0.198033f,0.822411f)),
            new Pose(21, new Quaternion(-0.178342f,0.870272f,0.288023f,0.357581f), new Quaternion(0.301318f,0.245055f,-0.039286f,0.920658f), new Quaternion(-0.101907f,0.524192f,0.194445f,0.822817f)),
            new Pose(24, new Quaternion(-0.189981f,0.880576f,0.27286f,0.337701f), new Quaternion(0.236271f,0.238658f,-0.033654f,0.941321f), new Quaternion(-0.105587f,0.524582f,0.188754f,0.82343f)),
            new Pose(27, new Quaternion(-0.198448f,0.887722f,0.285216f,0.302027f), new Quaternion(0.231096f,0.238494f,-0.033036f,0.942668f), new Quaternion(-0.113593f,0.525345f,0.176357f,0.824626f)),
            new Pose(30, new Quaternion(-0.204594f,0.900092f,0.30269f,0.23739f), new Quaternion(0.231009f,0.236029f,-0.03364f,0.943289f), new Quaternion(-0.12211f,0.526026f,0.16314f,0.825695f)),
            new Pose(33, new Quaternion(-0.210703f,0.909915f,0.325316f,0.147746f), new Quaternion(0.231034f,0.236731f,-0.033468f,0.943113f), new Quaternion(-0.126858f,0.526347f,0.155758f,0.826199f)),
            new Pose(35, new Quaternion(-0.214434f,0.909809f,0.343895f,0.089457f), new Quaternion(0.231315f,0.244882f,-0.031468f,0.941029f), new Quaternion(-0.126539f,0.526327f,0.156254f,0.826167f)),
        };
        static readonly Pose[] heavy =
        {
            // Carry the weight over the apex without parking the blade.
            new Pose(0, new Quaternion(-0.17301054f,0.88315964f,0.43547432f,-0.02141326f), new Quaternion(0.41656317f,0.22929728f,-0.05587085f,0.87793868f), new Quaternion(-0.14658754f,0.51296361f,0.18546069f,0.82521801f)),
            new Pose(1, new Quaternion(-0.17852475f,0.89160093f,0.40847148f,-0.07954708f), new Quaternion(0.46954855f,0.22588884f,-0.06053470f,0.85137180f), new Quaternion(-0.15973042f,0.48638551f,0.17746725f,0.84048837f)),
            new Pose(2, new Quaternion(-0.18412052f,0.89675996f,0.37400106f,-0.14847359f), new Quaternion(0.53059370f,0.22077318f,-0.06581882f,0.81571896f), new Quaternion(-0.17516985f,0.45391705f,0.16765424f,0.85741873f)),
            new Pose(3, new Quaternion(-0.18795996f,0.89694228f,0.34338462f,-0.20555438f), new Quaternion(0.57968841f,0.21562717f,-0.06999114f,0.78266692f), new Quaternion(-0.18788068f,0.42612591f,0.15921557f,0.87049869f)),
            new Pose(4, new Quaternion(-0.18933535f,0.89589433f,0.33010756f,-0.22924764f), new Quaternion(0.59967444f,0.21324043f,-0.07166776f,0.76797319f), new Quaternion(-0.19314612f,0.41432048f,0.15562046f,0.87567996f)),
            new Pose(5, new Quaternion(-0.18151880f,0.87828704f,0.36940841f,-0.24331099f), new Quaternion(0.66362131f,0.19881282f,-0.07949402f,0.71677117f), new Quaternion(-0.15726576f,0.43800910f,0.17060984f,0.86850895f)),
            // Carry the grip forward as the shoulder turns. The edge rises
            // close to vertical at 13-14, then falls through the unchanged
            // last approach and first contact keys (21 and 22).
            new Pose(6, new Quaternion(-0.22663429f,0.84747741f,0.41767359f,-0.23657498f), new Quaternion(0.70700710f,0.17320606f,-0.09950251f,0.67840981f), new Quaternion(-0.12720259f,0.51710820f,0.17527745f,0.82806789f)),
            new Pose(7, new Quaternion(-0.26318562f,0.83525635f,0.41687135f,-0.24351270f), new Quaternion(0.71940568f,0.17188043f,-0.09924508f,0.66562978f), new Quaternion(-0.12936731f,0.53265731f,0.16848826f,0.81923867f)),
            new Pose(8, new Quaternion(-0.28138076f,0.83581388f,0.39809533f,-0.25250772f), new Quaternion(0.71704543f,0.16298660f,-0.10894366f,0.66888900f), new Quaternion(-0.13107871f,0.53671351f,0.14772637f,0.82032548f)),
            new Pose(9, new Quaternion(-0.29619733f,0.84254516f,0.36454041f,-0.26361922f), new Quaternion(0.68875629f,0.15594710f,-0.11823405f,0.69808022f), new Quaternion(-0.13218677f,0.53096340f,0.12093721f,0.82823832f)),
            new Pose(10, new Quaternion(-0.35304118f,0.82651882f,0.33882057f,-0.27826101f), new Quaternion(0.67618977f,0.15910662f,-0.11561099f,0.70999054f), new Quaternion(-0.15391321f,0.53570284f,0.11172866f,0.82270888f)),
            new Pose(11, new Quaternion(-0.38430709f,0.82671543f,0.29781990f,-0.28311297f), new Quaternion(0.67023779f,0.14698924f,-0.12708214f,0.71625805f), new Quaternion(-0.17203387f,0.52771374f,0.09333828f,0.82656549f)),
            new Pose(12, new Quaternion(-0.38421662f,0.83869377f,0.26093932f,-0.28439589f), new Quaternion(0.67608123f,0.12280006f,-0.15027577f,0.71081046f), new Quaternion(-0.18332252f,0.51140440f,0.07195713f,0.83646910f)),
            new Pose(13, new Quaternion(-0.37705707f,0.84598980f,0.24247448f,-0.28867863f), new Quaternion(0.67489096f,0.10570641f,-0.16673369f,0.71101915f), new Quaternion(-0.18899806f,0.50018454f,0.05562574f,0.84320871f)),
            new Pose(14, new Quaternion(-0.35980460f,0.85272676f,0.24023782f,-0.29271746f), new Quaternion(0.67124836f,0.09830561f,-0.17350826f,0.71390233f), new Quaternion(-0.18673068f,0.49512957f,0.04420732f,0.84736301f)),
            new Pose(15, new Quaternion(-0.33445581f,0.85748540f,0.25568163f,-0.29577864f), new Quaternion(0.66635759f,0.10305153f,-0.16833345f,0.71903532f), new Quaternion(-0.17763429f,0.49753627f,0.03883023f,0.84817211f)),
            new Pose(16, new Quaternion(-0.29952267f,0.86211687f,0.28515891f,-0.29278844f), new Quaternion(0.65877137f,0.11853109f,-0.15319714f,0.72698095f), new Quaternion(-0.16401244f,0.50528573f,0.04308767f,0.84612629f)),
            new Pose(17, new Quaternion(-0.25772236f,0.86518057f,0.32657418f,-0.27998408f), new Quaternion(0.64694862f,0.14186649f,-0.13175983f,0.73754372f), new Quaternion(-0.15066001f,0.51599200f,0.06228213f,0.84093683f)),
            new Pose(18, new Quaternion(-0.21446016f,0.86573045f,0.37308908f,-0.25558201f), new Quaternion(0.62670772f,0.16736976f,-0.10978202f,0.75310869f), new Quaternion(-0.13962367f,0.52594582f,0.09047338f,0.83408680f)),
            new Pose(19, new Quaternion(-0.17308030f,0.86548959f,0.41588962f,-0.21910453f), new Quaternion(0.59781066f,0.18959861f,-0.09218453f,0.77341890f), new Quaternion(-0.12775039f,0.53242739f,0.12138163f,0.82792959f)),
            new Pose(20, new Quaternion(-0.13277943f,0.86431367f,0.45325471f,-0.17289207f), new Quaternion(0.56729743f,0.20748488f,-0.07922934f,0.79299833f), new Quaternion(-0.11153375f,0.53676813f,0.15460074f,0.82191168f)),
            new Pose(21, new Quaternion(-0.095738f,0.860815f,0.485524f,-0.11874f), new Quaternion(0.543011f,0.218594f,-0.071728f,0.807596f), new Quaternion(-0.097935f,0.538713f,0.182722f,0.816584f)),
            new Pose(22, new Quaternion(-0.068101f,0.853198f,0.513717f,-0.059246f), new Quaternion(0.532139f,0.220523f,-0.070459f,0.814391f), new Quaternion(-0.091611f,0.538969f,0.191813f,0.815063f)),
            new Pose(23, new Quaternion(-0.055016f,0.846723f,0.52914f,0.006708f), new Quaternion(0.538029f,0.219456f,-0.071122f,0.810744f), new Quaternion(-0.090282f,0.538151f,0.194754f,0.815055f)),
            new Pose(24, new Quaternion(-0.05366f,0.841262f,0.53194f,0.080241f), new Quaternion(0.552642f,0.216723f,-0.072759f,0.801451f), new Quaternion(-0.091301f,0.536464f,0.195249f,0.815934f)),
            new Pose(25, new Quaternion(-0.0577f,0.836156f,0.523395f,0.153534f), new Quaternion(0.568321f,0.213591f,-0.074449f,0.791105f), new Quaternion(-0.093418f,0.53415f,0.194886f,0.817299f)),
            new Pose(26, new Quaternion(-0.063025f,0.831615f,0.50801f,0.215338f), new Quaternion(0.578313f,0.211349f,-0.075381f,0.784349f), new Quaternion(-0.095839f,0.531494f,0.194509f,0.818838f)),
            new Pose(27, new Quaternion(-0.073586f,0.82935f,0.490536f,0.257175f), new Quaternion(0.577946f,0.211015f,-0.074991f,0.784747f), new Quaternion(-0.097505f,0.528754f,0.195342f,0.820216f)),
            new Pose(28, new Quaternion(-0.086437f,0.831333f,0.47181f,0.28073f), new Quaternion(0.564923f,0.21306f,-0.073014f,0.793811f), new Quaternion(-0.098657f,0.526327f,0.196549f,0.82135f)),
            new Pose(29, new Quaternion(-0.099168f,0.835616f,0.453822f,0.293184f), new Quaternion(0.539652f,0.217241f,-0.06954f,0.810399f), new Quaternion(-0.099514f,0.524613f,0.197339f,0.822153f)),
            new Pose(30, new Quaternion(-0.111033f,0.841835f,0.436505f,0.297404f), new Quaternion(0.502139f,0.223198f,-0.064623f,0.832985f), new Quaternion(-0.100087f,0.52399f,0.197256f,0.8225f)),
            new Pose(33, new Quaternion(-0.138502f,0.855416f,0.393072f,0.30753f), new Quaternion(0.369328f,0.240206f,-0.047531f,0.896459f), new Quaternion(-0.101778f,0.524178f,0.194645f,0.822795f)),
            new Pose(36, new Quaternion(-0.152687f,0.857332f,0.368494f,0.325394f), new Quaternion(0.273292f,0.2488f,-0.035171f,0.928533f), new Quaternion(-0.102209f,0.524225f,0.193978f,0.822869f)),
            new Pose(39, new Quaternion(-0.156796f,0.868118f,0.340976f,0.324841f), new Quaternion(0.233096f,0.250401f,-0.030293f,0.939174f), new Quaternion(-0.102905f,0.524301f,0.192902f,0.822987f)),
            new Pose(42, new Quaternion(-0.159018f,0.87597f,0.332458f,0.311227f), new Quaternion(0.231314f,0.244851f,-0.031476f,0.941037f), new Quaternion(-0.103124f,0.524324f,0.192564f,0.823024f)),
            new Pose(45, new Quaternion(-0.160736f,0.87472f,0.338552f,0.307264f), new Quaternion(0.231487f,0.250134f,-0.030176f,0.939647f), new Quaternion(-0.103318f,0.524345f,0.192263f,0.823057f)),
            new Pose(48, new Quaternion(-0.16319f,0.877374f,0.341355f,0.29506f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.105801f,0.524604f,0.188425f,0.823464f)),
            new Pose(51, new Quaternion(-0.167833f,0.884199f,0.338829f,0.274262f), new Quaternion(0.231517f,0.251067f,-0.029946f,0.939398f), new Quaternion(-0.110728f,0.525085f,0.180796f,0.824219f)),
            new Pose(54, new Quaternion(-0.174372f,0.89269f,0.336972f,0.243204f), new Quaternion(0.231362f,0.246298f,-0.03112f,0.94066f), new Quaternion(-0.116354f,0.52558f,0.172076f,0.824995f)),
            new Pose(57, new Quaternion(-0.182253f,0.901178f,0.336979f,0.202751f), new Quaternion(0.231128f,0.239422f,-0.032809f,0.942433f), new Quaternion(-0.122268f,0.526037f,0.162894f,0.825713f)),
            new Pose(60, new Quaternion(-0.191989f,0.907898f,0.338747f,0.155283f), new Quaternion(0.230925f,0.233706f,-0.034209f,0.943867f), new Quaternion(-0.127536f,0.526389f,0.154703f,0.826266f)),
            new Pose(63, new Quaternion(-0.204019f,0.91048f,0.343495f,0.106837f), new Quaternion(0.230945f,0.234239f,-0.034078f,0.943735f), new Quaternion(-0.130252f,0.526551f,0.150476f,0.82652f)),
            new Pose(65, new Quaternion(-0.212044f,0.909929f,0.347457f,0.079628f), new Quaternion(0.231106f,0.238777f,-0.032967f,0.942597f), new Quaternion(-0.13052f,0.526566f,0.150058f,0.826544f)),
        };
        // Grounded rise from low ready. The chest sinks over nine ticks.
        // Let the point rise as the elbow folds, dip past the belt, then
        // drive up. Keep the hand ahead of the chest in both camera views.
        // Carry the pommel outside the belt. Spread the wrist turn
        // from 5 to 8 across the forearm so the glove clears the cuff.
        // Rejoin the strike at age 14, before the first active frame.
        // Return to the shared follow-through at age 22.
        static readonly Pose[] lowRise =
        {
            new Pose(0, new Quaternion(-0.11266646f,0.88186653f,0.44825639f,-0.09318743f), new Quaternion(0.45506969f,0.22078316f,-0.06347116f,0.86031261f), new Quaternion(-0.16089362f,0.51782526f,0.16726821f,0.82340245f)),
            new Pose(1, new Quaternion(-0.12041451f,0.87531697f,0.46612730f,-0.04523153f), new Quaternion(0.44327591f,0.21564593f,-0.06526093f,0.86760839f), new Quaternion(-0.08493703f,0.61967790f,0.13710206f,0.76810678f)),
            new Pose(2, new Quaternion(-0.13370978f,0.87024831f,0.47404217f,0.00857844f), new Quaternion(0.42536457f,0.20824720f,-0.06731531f,0.87816100f), new Quaternion(-0.03019600f,0.71777611f,0.11169985f,0.68659217f)),
            new Pose(3, new Quaternion(-0.13083170f,0.82785132f,0.54195710f,0.06186887f), new Quaternion(0.48668470f,0.20891226f,-0.07228987f,0.84514369f), new Quaternion(-0.00465276f,0.79954917f,0.15297499f,0.58077373f)),
            new Pose(4, new Quaternion(-0.12103788f,0.77267794f,0.61124662f,0.12122792f), new Quaternion(0.52674804f,0.20033398f,-0.07821050f,0.82236605f), new Quaternion(0.00379619f,0.86283235f,0.20295233f,0.46294305f)),
            new Pose(5, new Quaternion(-0.09999063f,0.71210955f,0.66500026f,0.20168420f), new Quaternion(0.53547145f,0.19460214f,-0.08243190f,0.81768290f), new Quaternion(-0.00411376f,0.90512943f,0.25778560f,0.33803902f)),
            new Pose(6, new Quaternion(-0.06912985f,0.69313150f,0.67303273f,0.24862972f), new Quaternion(0.55484460f,0.23785924f,-0.05521241f,0.79531254f), new Quaternion(0.00312000f,0.91163864f,0.25840374f,0.31958216f)),
            new Pose(7, new Quaternion(-0.06412935f,0.69109257f,0.68729252f,0.21426030f), new Quaternion(0.63680205f,0.22290125f,-0.06103763f,0.73557637f), new Quaternion(0.01035241f,0.91775063f,0.25890928f,0.30098605f)),
            new Pose(8, new Quaternion(-0.07048039f,0.60061832f,0.72566933f,0.32816790f), new Quaternion(0.68359459f,0.19943861f,-0.07649780f,0.69790455f), new Quaternion(0.01758030f,0.92346271f,0.25930200f,0.28225878f)),
            new Pose(9, new Quaternion(-0.11494295f,0.64290168f,0.71340411f,0.25400811f), new Quaternion(0.70444381f,0.19670116f,-0.07588688f,0.67772321f), new Quaternion(0.03156138f,0.89197468f,0.25379846f,0.37278867f)),
            new Pose(10, new Quaternion(-0.11929054f,0.68979404f,0.69419518f,0.16747240f), new Quaternion(0.72455916f,0.18607685f,-0.08315469f,0.65838797f), new Quaternion(-0.01293351f,0.84424873f,0.22403629f,0.48670787f)),
            new Pose(11, new Quaternion(-0.09429591f,0.73187957f,0.67088056f,0.07334748f), new Quaternion(0.71544055f,0.14785386f,-0.12502490f,0.67130680f), new Quaternion(-0.08684189f,0.77887542f,0.22198129f,0.58011713f)),
            new Pose(12, new Quaternion(-0.07715994f,0.78039500f,0.62046426f,0.00735484f), new Quaternion(0.65807356f,0.11378120f,-0.15731222f,0.72749288f), new Quaternion(-0.14946878f,0.69985637f,0.20192887f,0.66864406f)),
            new Pose(13, new Quaternion(-0.08810900f,0.83728845f,0.53885886f,-0.02856533f), new Quaternion(0.58804917f,0.11001420f,-0.15071986f,0.78700608f), new Quaternion(-0.17538399f,0.60308748f,0.18098863f,0.75681507f)),
            new Pose(14, new Quaternion(-0.10544571f,0.89789197f,0.42537768f,-0.04153357f), new Quaternion(0.51544137f,0.16057779f,-0.10440763f,0.83524488f), new Quaternion(-0.18583501f,0.49310182f,0.17862026f,0.83090959f)),
            new Pose(15, new Quaternion(-0.12659916f,0.92637644f,0.35249639f,-0.03931454f), new Quaternion(0.40018172f,0.15240751f,-0.09028115f,0.89915285f), new Quaternion(-0.20062459f,0.45701933f,0.15934525f,0.85175830f)),
            new Pose(16, new Quaternion(-0.13843252f,0.93995399f,0.30962680f,-0.03813366f), new Quaternion(0.31787589f,0.14707571f,-0.07561571f,0.93359837f), new Quaternion(-0.18472813f,0.43776949f,0.16598201f,0.86410842f)),
            new Pose(17, new Quaternion(-0.14336949f,0.94318587f,0.29757536f,-0.03597920f), new Quaternion(0.29011618f,0.14697174f,-0.06951978f,0.94307948f), new Quaternion(-0.16644084f,0.42979928f,0.18395622f,0.86817633f)),
            new Pose(18, new Quaternion(-0.16393230f,0.93996930f,0.29795423f,-0.02841124f), new Quaternion(0.31151092f,0.15654213f,-0.07091394f,0.93457302f), new Quaternion(-0.14917713f,0.43723569f,0.19798566f,0.86450726f)),
            new Pose(19, new Quaternion(-0.18906696f,0.93021419f,0.31419441f,-0.01539854f), new Quaternion(0.39112348f,0.16993174f,-0.08065333f,0.90091102f), new Quaternion(-0.12562331f,0.45387351f,0.21100061f,0.85656078f)),
            new Pose(20, new Quaternion(-0.22603685f,0.91608246f,0.33112087f,0.00769628f), new Quaternion(0.49065998f,0.17776248f,-0.09090660f,0.84816819f), new Quaternion(-0.10761397f,0.47326129f,0.21230219f,0.84815727f)),
            new Pose(21, new Quaternion(-0.27403385f,0.89128449f,0.35932824f,0.03742481f), new Quaternion(0.58072732f,0.17685414f,-0.09916885f,0.78844400f), new Quaternion(-0.09776282f,0.49051599f,0.20453333f,0.84142891f)),
        };

        internal static int RiseTicks => lowRise.Length;
        internal static Pose RiseFromReady(int age) => lowRise[age];

        static readonly Pose[] up =
        {
            // Sweep low first, then lift through the target.
            new Pose(0, new Quaternion(-0.11796754f,0.90357141f,0.38208262f,-0.15380262f), new Quaternion(0.34880079f,0.15623008f,-0.07862609f,0.92073238f), new Quaternion(-0.13271598f,0.43364518f,0.16851626f,0.87518032f)),
            new Pose(1, new Quaternion(-0.05161977f,0.92056166f,0.35176933f,-0.16174044f), new Quaternion(0.42260865f,0.17553173f,-0.08305088f,0.88526442f), new Quaternion(-0.15569311f,0.46104878f,0.18374706f,0.85406715f)),
            new Pose(2, new Quaternion(0.01586416f,0.92039032f,0.35319836f,-0.16697574f), new Quaternion(0.51422415f,0.19298262f,-0.08389442f,0.83144029f), new Quaternion(-0.14557797f,0.49262041f,0.20079682f,0.83415396f)),
            new Pose(3, new Quaternion(0.06634725f,0.90882430f,0.36946009f,-0.18203207f), new Quaternion(0.56553522f,0.20509072f,-0.07814829f,0.79498462f), new Quaternion(-0.12958337f,0.52300157f,0.20947261f,0.81596491f)),
            new Pose(4, new Quaternion(0.07997785f,0.91100255f,0.34612385f,-0.20946640f), new Quaternion(0.56092847f,0.21625208f,-0.06835238f,0.79619234f), new Quaternion(-0.14280069f,0.55243678f,0.20150845f,0.79612556f)),
            new Pose(5, new Quaternion(0.08906776f,0.91130195f,0.31625680f,-0.24814779f), new Quaternion(0.57030183f,0.22009678f,-0.06550028f,0.78868431f), new Quaternion(-0.15339924f,0.57409644f,0.19780459f,0.77958662f)),
            new Pose(6, new Quaternion(0.09057724f,0.91072197f,0.27237643f,-0.29697194f), new Quaternion(0.58282905f,0.22130521f,-0.06615412f,0.77907505f), new Quaternion(-0.15954487f,0.58026172f,0.19688628f,0.77400101f)),
            new Pose(7, new Quaternion(0.07415791f,0.91255452f,0.21406591f,-0.34047121f), new Quaternion(0.58745994f,0.22078047f,-0.06637556f,0.77571972f), new Quaternion(-0.16087785f,0.58088151f,0.19535531f,0.77364804f)),
            new Pose(8, new Quaternion(0.04132744f,0.91744459f,0.14031929f,-0.36999725f), new Quaternion(0.57590467f,0.21950209f,-0.06768775f,0.78458334f), new Quaternion(-0.16157599f,0.57620481f,0.19327104f,0.77751368f)),
            new Pose(9, new Quaternion(0.01093086f,0.92032240f,0.05606701f,-0.38696730f), new Quaternion(0.53865325f,0.21570704f,-0.07039634f,0.81139849f), new Quaternion(-0.16260041f,0.55305604f,0.19279017f,0.79405420f)),
            new Pose(10, new Quaternion(-0.00626031f,0.92028127f,-0.02209056f,-0.39058315f), new Quaternion(0.47867770f,0.20141082f,-0.07594510f,0.85119544f), new Quaternion(-0.16072143f,0.51570312f,0.19427474f,0.81882613f)),
            new Pose(11, new Quaternion(-0.00915103f,0.92215838f,-0.07798432f,-0.37875932f), new Quaternion(0.41457706f,0.17673686f,-0.08125554f,0.88898115f), new Quaternion(-0.15299207f,0.47311949f,0.19692393f,0.84496884f)),
            new Pose(12, new Quaternion(-0.00602778f,0.92932990f,-0.09822996f,-0.35589393f), new Quaternion(0.36107357f,0.14732955f,-0.08472353f,0.91691974f), new Quaternion(-0.14720121f,0.43383323f,0.19926842f,0.86626360f)),
            new Pose(13, new Quaternion(-0.00533558f,0.94169456f,-0.08952339f,-0.32429684f), new Quaternion(0.32484959f,0.11993097f,-0.08714634f,0.93407431f), new Quaternion(-0.15001035f,0.40329178f,0.19776353f,0.88076229f)),
            new Pose(14, new Quaternion(-0.0096f,0.956264f,-0.064314f,-0.285184f), new Quaternion(0.304057f,0.10349f,-0.08759f,0.942957f), new Quaternion(-0.160614f,0.385586f,0.192813f,0.88789f)),
            new Pose(15, new Quaternion(-0.006106f,0.965023f,-0.038368f,-0.259272f), new Quaternion(0.290613f,0.097958f,-0.085717f,0.947946f), new Quaternion(-0.173538f,0.374607f,0.187063f,0.891382f)),
            new Pose(16, new Quaternion(0.003255f,0.968478f,-0.014998f,-0.248625f), new Quaternion(0.293718f,0.096669f,-0.08703f,0.947001f), new Quaternion(-0.175878f,0.375355f,0.180401f,0.891982f)),
            new Pose(17, new Quaternion(-0.043661f,0.977054f,-0.012704f,-0.20808f), new Quaternion(0.247534f,0.110252f,-0.069962f,0.96004f), new Quaternion(-0.178446f,0.388185f,0.182098f,0.885613f)),
            new Pose(18, new Quaternion(-0.108996f,0.978144f,-0.01318f,-0.17658f), new Quaternion(0.213915f,0.129577f,-0.056112f,0.966593f), new Quaternion(-0.165285f,0.405501f,0.18688f,0.87939f)),
            new Pose(19, new Quaternion(-0.168732f,0.974666f,0.101668f,-0.10592f), new Quaternion(0.352645f,0.15196f,-0.081103f,0.919767f), new Quaternion(-0.15746f,0.433533f,0.195973f,0.865362f)),
            new Pose(20, new Quaternion(-0.221879f,0.950242f,0.214957f,-0.040045f), new Quaternion(0.49111f,0.165979f,-0.097938f,0.849511f), new Quaternion(-0.144255f,0.460975f,0.201708f,0.85206f)),
            new Pose(21, new Quaternion(-0.270456f,0.909471f,0.314945f,0.022933f), new Quaternion(0.593463f,0.171643f,-0.103734f,0.779474f), new Quaternion(-0.116591f,0.485845f,0.197717f,0.843367f)),
            new Pose(22, new Quaternion(-0.326641f,0.845141f,0.419349f,0.056466f), new Quaternion(0.643766f,0.17069f,-0.105622f,0.738427f), new Quaternion(-0.094392f,0.503821f,0.200624f,0.834868f)),
            new Pose(23, new Quaternion(-0.382279f,0.768774f,0.509325f,0.058628f), new Quaternion(0.660833f,0.167691f,-0.108034f,0.723538f), new Quaternion(-0.088601f,0.516582f,0.202273f,0.827272f)),
            new Pose(24, new Quaternion(-0.427972f,0.717274f,0.547956f,0.045846f), new Quaternion(0.658731f,0.16381f,-0.111598f,0.7258f), new Quaternion(-0.090478f,0.523389f,0.203414f,0.822496f)),
            new Pose(27, new Quaternion(-0.455009f,0.707987f,0.53989f,-0.015493f), new Quaternion(0.536109f,0.158961f,-0.107984f,0.821984f), new Quaternion(-0.122336f,0.509663f,0.165472f,0.835402f)),
            new Pose(30, new Quaternion(-0.476025f,0.737516f,0.476881f,-0.045327f), new Quaternion(0.423844f,0.161551f,-0.090145f,0.886641f), new Quaternion(-0.1513f,0.461978f,0.121661f,0.86538f)),
            new Pose(33, new Quaternion(-0.477494f,0.785988f,0.377468f,-0.108349f), new Quaternion(0.337684f,0.148495f,-0.07935f,0.926079f), new Quaternion(-0.173096f,0.378102f,0.080656f,0.905854f)),
            new Pose(36, new Quaternion(-0.479927f,0.802619f,0.324263f,-0.142572f), new Quaternion(0.278893f,0.147596f,-0.066805f,0.946558f), new Quaternion(-0.182958f,0.330282f,0.05503f,0.924344f)),
            new Pose(39, new Quaternion(-0.440841f,0.823869f,0.329635f,-0.135056f), new Quaternion(0.262513f,0.156676f,-0.060463f,0.950202f), new Quaternion(-0.187206f,0.337298f,0.043614f,0.921565f)),
            new Pose(42, new Quaternion(-0.381182f,0.838946f,0.373118f,-0.107943f), new Quaternion(0.283144f,0.15994f,-0.063872f,0.943488f), new Quaternion(-0.180898f,0.388215f,0.062336f,0.901487f)),
            new Pose(45, new Quaternion(-0.311872f,0.846899f,0.425823f,-0.064595f), new Quaternion(0.306334f,0.164925f,-0.066967f,0.935133f), new Quaternion(-0.16619f,0.457657f,0.093914f,0.868396f)),
            new Pose(48, new Quaternion(-0.242715f,0.858513f,0.451414f,-0.016437f), new Quaternion(0.299788f,0.181158f,-0.060256f,0.934708f), new Quaternion(-0.148884f,0.512732f,0.122184f,0.836666f)),
            new Pose(50, new Quaternion(-0.206072f,0.865852f,0.455841f,0.006537f), new Quaternion(0.28348f,0.200019f,-0.051399f,0.936477f), new Quaternion(-0.137012f,0.526895f,0.139942f,0.827059f)),
        };
        static readonly Pose[] down =
        {
            // Build height before the low diagonal and keep the cutting edge ahead.
            new Pose(0, new Quaternion(-0.16593234f,0.89119190f,0.42124304f,-0.02824445f), new Quaternion(0.38520439f,0.22927122f,-0.05347949f,0.89229605f), new Quaternion(-0.13112329f,0.51924953f,0.17693662f,0.82576028f)),
            new Pose(1, new Quaternion(-0.15489796f,0.91346722f,0.36362826f,-0.09674061f), new Quaternion(0.36596326f,0.22652457f,-0.05263546f,0.90110322f), new Quaternion(-0.10920264f,0.50838144f,0.15076171f,0.84076989f)),
            new Pose(2, new Quaternion(-0.14252694f,0.92786010f,0.30287569f,-0.16440199f), new Quaternion(0.34655524f,0.22367461f,-0.05176743f,0.90949946f), new Quaternion(-0.08711719f,0.49674617f,0.12435930f,0.85451074f)),
            new Pose(3, new Quaternion(-0.13649036f,0.93176043f,0.27436450f,-0.19472288f), new Quaternion(0.33768064f,0.22234537f,-0.05136504f,0.91317904f), new Quaternion(-0.07703288f,0.49120852f,0.11229376f,0.86033147f)),
            new Pose(4, new Quaternion(-0.13484235f,0.92857176f,0.25232202f,-0.23644369f), new Quaternion(0.32934383f,0.21291896f,-0.05381142f,0.91831503f), new Quaternion(-0.05806299f,0.48842320f,0.10072867f,0.86482669f)),
            new Pose(5, new Quaternion(-0.14009816f,0.92266693f,0.22488674f,-0.28015029f), new Quaternion(0.31343452f,0.19571521f,-0.05774963f,0.92742619f), new Quaternion(-0.03873432f,0.48805583f,0.08768815f,0.86753210f)),
            new Pose(6, new Quaternion(-0.15296261f,0.91669215f,0.18390822f,-0.32008702f), new Quaternion(0.29008635f,0.17027026f,-0.06199297f,0.93968868f), new Quaternion(-0.02608749f,0.48646231f,0.07378756f,0.87018921f)),
            new Pose(7, new Quaternion(-0.16722510f,0.91332527f,0.14264265f,-0.34282034f), new Quaternion(0.26422314f,0.14368660f,-0.06463558f,0.95150540f), new Quaternion(-0.01637248f,0.48565887f,0.06247632f,0.87175921f)),
            new Pose(8, new Quaternion(-0.18417935f,0.91753821f,0.11806506f,-0.33205759f), new Quaternion(0.24044308f,0.12786326f,-0.06329267f,0.96012090f), new Quaternion(-0.01065843f,0.49079258f,0.05934778f,0.86918748f)),
            new Pose(9, new Quaternion(-0.18166128f,0.93100957f,0.11623464f,-0.29446538f), new Quaternion(0.23809945f,0.12095931f,-0.06452611f,0.96151645f), new Quaternion(-0.00400501f,0.49194146f,0.06723266f,0.86801920f)),
            new Pose(10, new Quaternion(-0.17298815f,0.94927850f,0.12175091f,-0.23264168f), new Quaternion(0.24068510f,0.12112930f,-0.06515775f,0.96080843f), new Quaternion(-0.00481913f,0.49058335f,0.08524325f,0.86720144f)),
            new Pose(11, new Quaternion(-0.16084163f,0.96506740f,0.13881324f,-0.15331590f), new Quaternion(0.24225287f,0.12889979f,-0.06347376f,0.95951523f), new Quaternion(-0.01536260f,0.48702430f,0.11381920f,0.86580397f)),
            new Pose(12, new Quaternion(-0.14941895f,0.97051144f,0.17734629f,-0.06580139f), new Quaternion(0.24078477f,0.14314108f,-0.05930493f,0.95813164f), new Quaternion(-0.03620217f,0.48029568f,0.15002418f,0.86342238f)),
            new Pose(13, new Quaternion(-0.13707947f,0.95936742f,0.24595007f,0.01821910f), new Quaternion(0.23693155f,0.15715585f,-0.05474059f,0.95716715f), new Quaternion(-0.06184807f,0.46559577f,0.18552366f,0.86312014f)),
            new Pose(14, new Quaternion(-0.12566467f,0.92826726f,0.33814001f,0.09049651f), new Quaternion(0.23176765f,0.16334892f,-0.05202896f,0.95754576f), new Quaternion(-0.08751816f,0.44068078f,0.21070076f,0.86818559f)),
            new Pose(15, new Quaternion(-0.116776f,0.877714f,0.441117f,0.146276f), new Quaternion(0.227466f,0.157764f,-0.052498f,0.959486f), new Quaternion(-0.106252f,0.410723f,0.22134f,0.878081f)),
            new Pose(16, new Quaternion(-0.109554f,0.811112f,0.546585f,0.177031f), new Quaternion(0.226438f,0.139686f,-0.056768f,0.962284f), new Quaternion(-0.112974f,0.383666f,0.217986f,0.890236f)),
            new Pose(17, new Quaternion(-0.105349f,0.773903f,0.596215f,0.185751f), new Quaternion(0.238387f,0.131886f,-0.061707f,0.960193f), new Quaternion(-0.116014f,0.371166f,0.216383f,0.895519f)),
            new Pose(18, new Quaternion(-0.112247f,0.761143f,0.610419f,0.188281f), new Quaternion(0.236714f,0.1282f,-0.062257f,0.96107f), new Quaternion(-0.116804f,0.367893f,0.215958f,0.896869f)),
            new Pose(19, new Quaternion(-0.119039f,0.767625f,0.605046f,0.174645f), new Quaternion(0.225108f,0.118072f,-0.061831f,0.965175f), new Quaternion(-0.117612f,0.36453f,0.215519f,0.898241f)),
            new Pose(20, new Quaternion(-0.15041f,0.78307f,0.573232f,0.188635f), new Quaternion(0.253927f,0.136473f,-0.064272f,0.955387f), new Quaternion(-0.110313f,0.394471f,0.219345f,0.885501f)),
            new Pose(21, new Quaternion(-0.180418f,0.7848f,0.551739f,0.217076f), new Quaternion(0.36496f,0.167961f,-0.073455f,0.912796f), new Quaternion(-0.09745f,0.445785f,0.225002f,0.860903f)),
            new Pose(22, new Quaternion(-0.206889f,0.772483f,0.541764f,0.258764f), new Quaternion(0.483271f,0.196129f,-0.075733f,0.849851f), new Quaternion(-0.086876f,0.49397f,0.226727f,0.83489f)),
            new Pose(23, new Quaternion(-0.216074f,0.758989f,0.547036f,0.279283f), new Quaternion(0.526571f,0.20982f,-0.072404f,0.820644f), new Quaternion(-0.087737f,0.514974f,0.218676f,0.824187f)),
            new Pose(24, new Quaternion(-0.213795f,0.762885f,0.550567f,0.26301f), new Quaternion(0.495705f,0.210383f,-0.071836f,0.839557f), new Quaternion(-0.095358f,0.507981f,0.208745f,0.830233f)),
            new Pose(25, new Quaternion(-0.215679f,0.791035f,0.528553f,0.21995f), new Quaternion(0.415828f,0.198122f,-0.071163f,0.884743f), new Quaternion(-0.105518f,0.477123f,0.200715f,0.849078f)),
            new Pose(26, new Quaternion(-0.224419f,0.827427f,0.48626f,0.168973f), new Quaternion(0.330236f,0.178491f,-0.06662f,0.924471f), new Quaternion(-0.117408f,0.434997f,0.191077f,0.872056f)),
            new Pose(27, new Quaternion(-0.233672f,0.858127f,0.441062f,0.120333f), new Quaternion(0.26639f,0.159005f,-0.060616f,0.948725f), new Quaternion(-0.129097f,0.392656f,0.179402f,0.892732f)),
            new Pose(30, new Quaternion(-0.242292f,0.889002f,0.387124f,0.033226f), new Quaternion(0.226139f,0.134664f,-0.057948f,0.963f), new Quaternion(-0.151847f,0.325114f,0.142503f,0.922462f)),
            new Pose(33, new Quaternion(-0.245053f,0.866561f,0.428351f,0.074403f), new Quaternion(0.231032f,0.154076f,-0.054219f,0.959138f), new Quaternion(-0.161547f,0.369528f,0.109125f,0.908539f)),
            new Pose(36, new Quaternion(-0.248133f,0.795783f,0.535317f,0.136364f), new Quaternion(0.290263f,0.177743f,-0.059625f,0.938403f), new Quaternion(-0.168624f,0.456626f,0.0893f,0.868956f)),
            new Pose(39, new Quaternion(-0.28138f,0.727927f,0.608745f,0.142746f), new Quaternion(0.324103f,0.182143f,-0.064213f,0.926098f), new Quaternion(-0.163328f,0.507581f,0.098651f,0.84021f)),
            new Pose(42, new Quaternion(-0.320978f,0.707967f,0.621301f,0.098693f), new Quaternion(0.326632f,0.174188f,-0.067557f,0.926502f), new Quaternion(-0.153696f,0.514323f,0.114301f,0.835934f)),
            new Pose(45, new Quaternion(-0.322319f,0.701895f,0.630052f,0.080553f), new Quaternion(0.349918f,0.197554f,-0.062528f,0.913575f), new Quaternion(-0.135759f,0.522768f,0.14232f,0.829474f)),
            new Pose(48, new Quaternion(-0.294767f,0.707462f,0.638149f,0.073321f), new Quaternion(0.386138f,0.237055f,-0.050283f,0.890041f), new Quaternion(-0.111903f,0.525194f,0.178977f,0.824389f)),
            new Pose(51, new Quaternion(-0.261155f,0.746797f,0.611152f,0.024191f), new Quaternion(0.406448f,0.236088f,-0.052308f,0.881094f), new Quaternion(-0.100431f,0.524029f,0.196725f,0.822561f)),
            new Pose(52, new Quaternion(-0.246679f,0.76583f,0.593841f,0.002425f), new Quaternion(0.410461f,0.235615f,-0.052824f,0.879327f), new Quaternion(-0.100067f,0.523988f,0.197287f,0.822497f)),
        };
        static readonly Pose[] forward =
        {
            // One lift, followed by a continuous cut into the original contact pair.
            new Pose(0, new Quaternion(-0.16331431f,0.89259783f,0.41421130f,-0.07089815f), new Quaternion(0.42079142f,0.23011089f,-0.05592391f,0.87570319f), new Quaternion(-0.15880594f,0.44893792f,0.17860106f,0.86100934f)),
            new Pose(1, new Quaternion(-0.14712904f,0.90275958f,0.34746680f,-0.20650670f), new Quaternion(0.46974235f,0.22887701f,-0.05963360f,0.85052999f), new Quaternion(-0.18842464f,0.30078297f,0.15610565f,0.92176829f)),
            new Pose(2, new Quaternion(-0.13697220f,0.89954796f,0.30808034f,-0.27773835f), new Quaternion(0.49551739f,0.22792360f,-0.06155661f,0.83589720f), new Quaternion(-0.20230968f,0.21737500f,0.14220176f,0.94424444f)),
            new Pose(3, new Quaternion(0.10192633f,-0.88488389f,-0.27692442f,0.36042251f), new Quaternion(0.56094869f,0.21860262f,-0.06855946f,0.79551811f), new Quaternion(-0.22230796f,0.11797498f,0.08411434f,0.96415033f)),
            new Pose(4, new Quaternion(0.06218946f,-0.86355416f,-0.24699695f,0.43520017f), new Quaternion(0.61788155f,0.20870330f,-0.07443807f,0.75440327f), new Quaternion(-0.21673066f,0.01891371f,0.03084105f,0.97556082f)),
            new Pose(5, new Quaternion(0.04060952f,-0.83051255f,-0.20971606f,0.51441126f), new Quaternion(0.65254238f,0.20291560f,-0.07686636f,0.72602015f), new Quaternion(-0.19515759f,-0.07530406f,0.02961435f,0.97742816f)),
            new Pose(6, new Quaternion(0.02595787f,-0.78613775f,-0.15564577f,0.59756843f), new Quaternion(0.66801673f,0.19872298f,-0.07911355f,0.71274390f), new Quaternion(-0.16828332f,-0.16887431f,0.06336511f,0.96909600f)),
            new Pose(7, new Quaternion(-0.01971690f,0.75350342f,0.10216531f,-0.64915799f), new Quaternion(0.66297307f,0.19731861f,-0.08092250f,0.71762360f), new Quaternion(-0.14275570f,-0.24290936f,0.10845063f,0.95333851f)),
            new Pose(8, new Quaternion(-0.02009242f,0.75386224f,0.08079556f,-0.65173622f), new Quaternion(0.64653666f,0.18852318f,-0.09006282f,0.73371523f), new Quaternion(-0.13337428f,-0.27010103f,0.15341384f,0.94112748f)),
            new Pose(9, new Quaternion(-0.00934353f,0.74936740f,0.06978257f,-0.65840078f), new Quaternion(0.63251248f,0.16500330f,-0.11044065f,0.74866864f), new Quaternion(-0.13682203f,-0.29127523f,0.18870821f,0.92780800f)),
            new Pose(10, new Quaternion(0.00650269f,0.73129209f,0.05753513f,-0.67960231f), new Quaternion(0.62398964f,0.12525380f,-0.14359415f,0.75784506f), new Quaternion(-0.15953670f,-0.31020083f,0.18954585f,0.91782125f)),
            new Pose(11, new Quaternion(0.02570304f,0.70142752f,0.04567241f,-0.71081138f), new Quaternion(0.62353555f,0.07126248f,-0.18993842f,0.75501555f), new Quaternion(-0.18297732f,-0.33406933f,0.16774540f,0.90927359f)),
            new Pose(12, new Quaternion(0.04480927f,0.66939625f,0.02847570f,-0.74100603f), new Quaternion(0.62840691f,0.01129279f,-0.24698177f,0.73754812f), new Quaternion(-0.20489681f,-0.36224526f,0.13190983f,0.89966409f)),
            new Pose(13, new Quaternion(0.061436f,0.644436f,-0.001659f,-0.762184f), new Quaternion(0.626683f,-0.043429f,-0.302967f,0.716654f), new Quaternion(-0.218981f,-0.390425f,0.084491f,0.890212f)),
            new Pose(14, new Quaternion(0.074607f,0.625294f,-0.047716f,-0.775348f), new Quaternion(0.610301f,-0.080736f,-0.335416f,0.7131f), new Quaternion(-0.230276f,-0.406557f,0.03917f,0.883261f)),
            new Pose(15, new Quaternion(0.070169f,0.602945f,-0.086377f,-0.789983f), new Quaternion(0.590434f,-0.118926f,-0.366883f,0.708972f), new Quaternion(-0.23334f,-0.417943f,-0.009943f,0.877939f)),
            new Pose(16, new Quaternion(-0.06186f,-0.573734f,0.11702f,0.808275f), new Quaternion(0.559757f,-0.153798f,-0.383551f,0.718267f), new Quaternion(-0.229531f,-0.418032f,-0.049568f,0.877558f)),
            new Pose(17, new Quaternion(-0.041532f,-0.553366f,0.117893f,0.823506f), new Quaternion(0.524219f,-0.172538f,-0.371837f,0.746433f), new Quaternion(-0.225501f,-0.386511f,-0.071954f,0.891393f)),
            new Pose(18, new Quaternion(-0.005393f,-0.580014f,0.093816f,0.809168f), new Quaternion(0.500301f,-0.142708f,-0.319302f,0.792073f), new Quaternion(-0.222036f,-0.284426f,-0.075037f,0.929608f)),
            new Pose(19, new Quaternion(0.025855f,-0.627206f,0.053279f,0.776598f), new Quaternion(0.464418f,-0.091219f,-0.252176f,0.84404f), new Quaternion(-0.223237f,-0.148325f,-0.071395f,0.960764f)),
            new Pose(20, new Quaternion(0.047563f,-0.688247f,0.00173f,0.723914f), new Quaternion(0.414365f,-0.026747f,-0.18495f,0.890719f), new Quaternion(-0.224851f,0.003669f,-0.057825f,0.972669f)),
            new Pose(21, new Quaternion(0.064822f,-0.757963f,-0.052879f,0.646911f), new Quaternion(0.357862f,0.049989f,-0.124879f,0.924035f), new Quaternion(-0.222161f,0.162946f,-0.03708f,0.960582f)),
            new Pose(22, new Quaternion(0.077191f,-0.829192f,-0.103127f,0.543918f), new Quaternion(0.297714f,0.138398f,-0.074075f,0.941661f), new Quaternion(-0.214771f,0.321114f,-0.011615f,0.922293f)),
            new Pose(23, new Quaternion(-0.080725f,0.885276f,0.14593f,-0.434136f), new Quaternion(0.230753f,0.229034f,-0.035351f,0.945011f), new Quaternion(-0.203038f,0.46037f,0.024347f,0.863853f)),
            new Pose(24, new Quaternion(-0.08067f,0.915251f,0.164511f,-0.35881f), new Quaternion(0.231346f,0.24583f,-0.031235f,0.940782f), new Quaternion(-0.178078f,0.50802f,0.074226f,0.839461f)),
            // Keep the returning grip forward while the chest turns back over the rear hip.
            new Pose(27, new Quaternion(-0.10193415f,0.93396243f,0.18555288f,-0.28791274f), new Quaternion(0.23127188f,0.25942258f,-0.02783089f,0.93725060f), new Quaternion(-0.12211883f,0.53435905f,0.17588753f,0.81768635f)),
            new Pose(30, new Quaternion(-0.14849301f,0.93204797f,0.20130444f,-0.26213151f), new Quaternion(0.22312191f,0.26051325f,-0.02671158f,0.93895471f), new Quaternion(-0.12091748f,0.54858165f,0.19698729f,0.80351300f)),
            new Pose(33, new Quaternion(-0.18617806f,0.93365578f,0.20081415f,-0.23086423f), new Quaternion(0.21481184f,0.26110093f,-0.02569783f,0.94075597f), new Quaternion(-0.13648643f,0.56051113f,0.19123040f,0.79412194f)),
            new Pose(36, new Quaternion(-0.22715961f,0.91631747f,0.23952240f,-0.22669323f), new Quaternion(0.21578866f,0.26114029f,-0.01465395f,0.94075835f), new Quaternion(-0.15316474f,0.54126570f,0.18230787f,0.80643403f)),
            new Pose(38, new Quaternion(-0.24056078f,0.90996574f,0.29361135f,-0.16698875f), new Quaternion(0.21298617f,0.25178063f,-0.03497610f,0.94340876f), new Quaternion(-0.16624048f,0.58009401f,0.17051156f,0.77896139f)),
            new Pose(40, new Quaternion(-0.27169154f,0.89353913f,0.32076522f,-0.15773780f), new Quaternion(0.21184126f,0.23370960f,-0.04049662f,0.94808393f), new Quaternion(-0.18134988f,0.57352162f,0.15459723f,0.78376327f)),
            new Pose(42, new Quaternion(-0.29757833f,0.88594909f,0.32295936f,-0.14912613f), new Quaternion(0.20641477f,0.19403859f,-0.06255152f,0.95698969f), new Quaternion(-0.19753732f,0.57711295f,0.13328430f,0.78112416f)),
            new Pose(44, new Quaternion(-0.32847776f,0.87544673f,0.31772702f,-0.15730517f), new Quaternion(0.20540286f,0.15880526f,-0.06700822f,0.96337970f), new Quaternion(-0.21136497f,0.55726497f,0.10962691f,0.79546373f)),
            new Pose(46, new Quaternion(-0.34803252f,0.85748852f,0.33078203f,-0.18485145f), new Quaternion(0.23171676f,0.11864209f,-0.07917574f,0.96226950f), new Quaternion(-0.21067329f,0.53247934f,0.11070141f,0.81229780f)),
            new Pose(48, new Quaternion(-0.36430958f,0.82060188f,0.37592737f,-0.22928085f), new Quaternion(0.28361682f,0.07669417f,-0.09385070f,0.95124737f), new Quaternion(-0.19350718f,0.49585597f,0.13843996f,0.83517436f)),
            new Pose(50, new Quaternion(-0.38140058f,0.77643490f,0.43181384f,-0.25538060f), new Quaternion(0.32967807f,0.02213693f,-0.11442612f,0.93687192f), new Quaternion(-0.16186860f,0.49166830f,0.17452722f,0.83761631f)),
            new Pose(51, new Quaternion(-0.37987953f,0.76411080f,0.45734522f,-0.25032296f), new Quaternion(0.34012376f,0.02088806f,-0.13088915f,0.93099278f), new Quaternion(-0.18094740f,0.49243254f,0.16262795f,0.83565566f)),
        };
        static readonly Pose[] back =
        {
            // Keep the outside arc as the rear foot takes the weight.
            new Pose(0, new Quaternion(-0.16327855f,0.91211612f,0.36653103f,-0.08390062f), new Quaternion(0.32006717f,0.18507593f,-0.06246531f,0.92703937f), new Quaternion(-0.15837882f,0.49818348f,0.17948925f,0.83337445f)),
            new Pose(1, new Quaternion(-0.16182300f,0.94314143f,0.28574196f,-0.05146941f), new Quaternion(0.26794647f,0.21201558f,-0.04535008f,0.93872118f), new Quaternion(-0.10975069f,0.52946992f,0.14990894f,0.82773408f)),
            new Pose(2, new Quaternion(-0.15345103f,0.94607404f,0.28402372f,-0.02696693f), new Quaternion(0.26667469f,0.24670981f,-0.03506895f,0.93101506f), new Quaternion(-0.04366564f,0.55596701f,0.14293843f,0.81765677f)),
            new Pose(3, new Quaternion(-0.18109748f,0.93480513f,0.29629007f,-0.07453371f), new Quaternion(0.27230929f,0.25409577f,-0.03349251f,0.92744878f), new Quaternion(-0.02978511f,0.56060281f,0.15580046f,0.81275061f)),
            new Pose(4, new Quaternion(-0.19388308f,0.93254697f,0.27205441f,-0.13693757f), new Quaternion(0.27133822f,0.24476334f,-0.03613321f,0.93014024f), new Quaternion(-0.02151016f,0.55509437f,0.13942066f,0.81973742f)),
            new Pose(5, new Quaternion(-0.19807089f,0.92454508f,0.25008075f,-0.20843207f), new Quaternion(0.26444307f,0.22795468f,-0.04019944f,0.93621073f), new Quaternion(-0.01668157f,0.54413484f,0.11751485f,0.83055961f)),
            new Pose(6, new Quaternion(-0.20669373f,0.91015426f,0.22600940f,-0.27895640f), new Quaternion(0.25203853f,0.20575389f,-0.04464231f,0.94453638f), new Quaternion(-0.02286739f,0.52941043f,0.09964162f,0.84218360f)),
            new Pose(7, new Quaternion(-0.21338102f,0.89888090f,0.20591636f,-0.32261452f), new Quaternion(0.25113109f,0.18392734f,-0.05047514f,0.94897638f), new Quaternion(-0.02567485f,0.51562907f,0.09228734f,0.85144026f)),
            new Pose(8, new Quaternion(-0.21755206f,0.89942911f,0.18795474f,-0.32919810f), new Quaternion(0.25402915f,0.16816594f,-0.05540525f,0.95085207f), new Quaternion(-0.02765000f,0.50423104f,0.09446129f,0.85794149f)),
            new Pose(9, new Quaternion(-0.21836892f,0.91576365f,0.17993840f,-0.28515632f), new Quaternion(0.26366804f,0.17042613f,-0.05671457f,0.94774340f), new Quaternion(-0.03078370f,0.50096839f,0.10506697f,0.85851265f)),
            new Pose(10, new Quaternion(-0.21625294f,0.93545550f,0.17921115f,-0.21457175f), new Quaternion(0.26866847f,0.18043841f,-0.05475370f,0.94459582f), new Quaternion(-0.04011645f,0.50219902f,0.12457516f,0.85479111f)),
            new Pose(11, new Quaternion(-0.21376404f,0.94915826f,0.19527085f,-0.12358324f), new Quaternion(0.26650793f,0.19906019f,-0.04890779f,0.94178373f), new Quaternion(-0.05763453f,0.50997374f,0.15469440f,0.84420062f)),
            new Pose(12, new Quaternion(-0.20969255f,0.94746136f,0.24034577f,-0.02408153f), new Quaternion(0.25818053f,0.22092869f,-0.04136155f,0.93958637f), new Quaternion(-0.08010519f,0.52046525f,0.19069913f,0.82845213f)),
            new Pose(13, new Quaternion(-0.20066345f,0.92538919f,0.31388591f,0.06974711f), new Quaternion(0.24401359f,0.23529392f,-0.03552002f,0.94012364f), new Quaternion(-0.09863123f,0.52602198f,0.21685631f,0.81642275f)),
            new Pose(14, new Quaternion(-0.18545567f,0.88785315f,0.39657887f,0.14159159f), new Quaternion(0.22601364f,0.23622333f,-0.03293628f,0.94447423f), new Quaternion(-0.10709945f,0.52340692f,0.22267260f,0.81547030f)),
            new Pose(15, new Quaternion(-0.170551f,0.848556f,0.467933f,0.178615f), new Quaternion(0.20998f,0.225074f,-0.033319f,0.950863f), new Quaternion(-0.111412f,0.513077f,0.218667f,0.822511f)),
            new Pose(16, new Quaternion(-0.16504f,0.823429f,0.512822f,0.178159f), new Quaternion(0.205299f,0.205202f,-0.03702f,0.956229f), new Quaternion(-0.126886f,0.498232f,0.21742f,0.829695f)),
            new Pose(17, new Quaternion(-0.159141f,0.819857f,0.522809f,0.170823f), new Quaternion(0.204008f,0.190586f,-0.040017f,0.959404f), new Quaternion(-0.132521f,0.485797f,0.21261f,0.837398f)),
            new Pose(18, new Quaternion(-0.155925f,0.819458f,0.525049f,0.168822f), new Quaternion(0.203342f,0.187104f,-0.040657f,0.960204f), new Quaternion(-0.135893f,0.481122f,0.212063f,0.839693f)),
            new Pose(19, new Quaternion(-0.156955f,0.829621f,0.509638f,0.165418f), new Quaternion(0.208245f,0.185362f,-0.041985f,0.959433f), new Quaternion(-0.129481f,0.475753f,0.211016f,0.844018f)),
            new Pose(20, new Quaternion(-0.184334f,0.843316f,0.467295f,0.190983f), new Quaternion(0.24513f,0.200342f,-0.044965f,0.947498f), new Quaternion(-0.12441f,0.483925f,0.215026f,0.839108f)),
            new Pose(21, new Quaternion(-0.214484f,0.840802f,0.447329f,0.216669f), new Quaternion(0.330068f,0.20335f,-0.055987f,0.920092f), new Quaternion(-0.124422f,0.482183f,0.216947f,0.839615f)),
            new Pose(22, new Quaternion(-0.233554f,0.823694f,0.460148f,0.235043f), new Quaternion(0.410126f,0.202226f,-0.067034f,0.886796f), new Quaternion(-0.123177f,0.474524f,0.214667f,0.844732f)),
            new Pose(23, new Quaternion(-0.231203f,0.818067f,0.47339f,0.230683f), new Quaternion(0.434558f,0.196946f,-0.073526f,0.875765f), new Quaternion(-0.122819f,0.450599f,0.20352f,0.860497f)),
            new Pose(24, new Quaternion(-0.230859f,0.834259f,0.459119f,0.199814f), new Quaternion(0.404307f,0.18928f,-0.073803f,0.891775f), new Quaternion(-0.129877f,0.405825f,0.187908f,0.884946f)),
            new Pose(25, new Quaternion(-0.247873f,0.861455f,0.417963f,0.147519f), new Quaternion(0.344738f,0.178558f,-0.069121f,0.918964f), new Quaternion(-0.13769f,0.341756f,0.175208f,0.912988f)),
            new Pose(26, new Quaternion(-0.270278f,0.886113f,0.369576f,0.071887f), new Quaternion(0.282684f,0.168128f,-0.06121f,0.942378f), new Quaternion(-0.153605f,0.27015f,0.154765f,0.937802f)),
            new Pose(27, new Quaternion(-0.292952f,0.899913f,0.32273f,-0.013458f), new Quaternion(0.243347f,0.155892f,-0.056488f,0.955662f), new Quaternion(-0.168974f,0.191938f,0.126587f,0.958428f)),
            new Pose(28, new Quaternion(-0.308702f,0.902731f,0.28184f,-0.101712f), new Quaternion(0.226897f,0.144408f,-0.055699f,0.961541f), new Quaternion(-0.18108f,0.111927f,0.093985f,0.972548f)),
            new Pose(29, new Quaternion(-0.317658f,0.896069f,0.246903f,-0.1876f), new Quaternion(0.226155f,0.13493f,-0.057886f,0.962963f), new Quaternion(-0.188686f,0.033798f,0.061941f,0.979499f)),
            new Pose(30, new Quaternion(-0.322902f,0.883744f,0.211792f,-0.264337f), new Quaternion(0.225757f,0.128397f,-0.059418f,0.963856f), new Quaternion(-0.192204f,-0.039619f,0.031917f,0.980035f)),
            new Pose(31, new Quaternion(-0.325564f,0.867325f,0.177134f,-0.332235f), new Quaternion(0.225483f,0.123984f,-0.060451f,0.964433f), new Quaternion(-0.192469f,-0.107523f,0.004769f,0.975383f)),
            new Pose(32, new Quaternion(-0.327069f,0.847609f,0.142704f,-0.392709f), new Quaternion(0.225273f,0.120667f,-0.061226f,0.964854f), new Quaternion(-0.190397f,-0.170039f,-0.018958f,0.966683f)),
            new Pose(33, new Quaternion(-0.326586f,0.825689f,0.109095f,-0.446853f), new Quaternion(0.225099f,0.117937f,-0.061863f,0.965191f), new Quaternion(-0.186668f,-0.227277f,-0.03979f,0.954943f)),
            new Pose(36, new Quaternion(-0.321136f,0.742036f,0.006713f,-0.588396f), new Quaternion(0.224191f,0.104115f,-0.065077f,0.96678f), new Quaternion(-0.171473f,-0.373973f,-0.084682f,0.907508f)),
            new Pose(39, new Quaternion(0.307881f,-0.658763f,0.065595f,0.683328f), new Quaternion(0.223538f,0.094575f,-0.067285f,0.96776f), new Quaternion(-0.160064f,-0.465636f,-0.105173f,0.864003f)),
            new Pose(42, new Quaternion(0.294262f,-0.606643f,0.087442f,0.733313f), new Quaternion(0.223923f,0.100159f,-0.065994f,0.967198f), new Quaternion(-0.16384f,-0.49676f,-0.097809f,0.846652f)),
            new Pose(45, new Quaternion(0.285471f,-0.559142f,0.097327f,0.772266f), new Quaternion(0.224191f,0.104113f,-0.065078f,0.96678f), new Quaternion(-0.185087f,-0.500585f,-0.061894f,0.843402f)),
            new Pose(48, new Quaternion(0.287115f,-0.527713f,0.139871f,0.787096f), new Quaternion(0.224373f,0.106827f,-0.064448f,0.966484f), new Quaternion(-0.214195f,-0.490269f,-0.010436f,0.844777f)),
            new Pose(50, new Quaternion(0.28114f,-0.525611f,0.165649f,0.785655f), new Quaternion(0.225088f,0.11776f,-0.061904f,0.965213f), new Quaternion(-0.222593f,-0.472822f,0.008834f,0.852534f)),
        };
        static readonly Pose[] cross =
        {
            new Pose(0, new Quaternion(0.074259f,0.93679f,0.262322f,-0.219311f), new Quaternion(0.679991f,0.188415f,-0.087512f,0.703174f), new Quaternion(-0.191482f,0.031695f,-0.018346f,0.980813f)),
            new Pose(1, new Quaternion(0.218539f,0.840779f,0.120719f,-0.480373f), new Quaternion(0.664089f,0.085039f,-0.185305f,0.719316f), new Quaternion(-0.190924f,-0.116613f,-0.010376f,0.974598f)),
            new Pose(2, new Quaternion(-0.149009f,-0.621385f,0.015423f,0.769051f), new Quaternion(0.569124f,-0.010366f,-0.242627f,0.785571f), new Quaternion(-0.151725f,-0.2525f,0.05503f,0.954041f)),
            new Pose(3, new Quaternion(0.006357f,-0.514886f,-0.079067f,0.853581f), new Quaternion(0.559404f,-0.014031f,-0.241465f,0.792821f), new Quaternion(-0.124821f,-0.284515f,0.105694f,0.944616f)),
            new Pose(4, new Quaternion(0.046154f,-0.595638f,-0.1773f,0.78208f), new Quaternion(0.576533f,0.020667f,-0.219336f,0.786813f), new Quaternion(-0.159075f,-0.261238f,0.069347f,0.949548f)),
            new Pose(5, new Quaternion(0.056043f,-0.652419f,-0.209442f,0.726183f), new Quaternion(0.613362f,0.040924f,-0.214171f,0.759106f), new Quaternion(-0.203736f,-0.255326f,0.06565f,0.942863f)),
            new Pose(6, new Quaternion(0.063244f,-0.697035f,-0.214344f,0.681321f), new Quaternion(0.633333f,0.042136f,-0.219056f,0.741032f), new Quaternion(-0.224027f,-0.259956f,0.053603f,0.937743f)),
            new Pose(7, new Quaternion(0.072071f,-0.726754f,-0.205557f,0.651445f), new Quaternion(0.642811f,0.024899f,-0.238718f,0.727453f), new Quaternion(-0.227461f,-0.264811f,0.045666f,0.935976f)),
            new Pose(8, new Quaternion(0.077818f,-0.744606f,-0.17772f,0.638688f), new Quaternion(0.634273f,-0.022859f,-0.28484f,0.71836f), new Quaternion(-0.216646f,-0.260666f,0.064909f,0.938565f)),
            new Pose(9, new Quaternion(0.09306f,-0.739391f,-0.138041f,0.652369f), new Quaternion(0.599297f,-0.081421f,-0.328616f,0.725414f), new Quaternion(-0.218366f,-0.235235f,0.097963f,0.942011f)),
            new Pose(10, new Quaternion(-0.125906f,0.726407f,0.103964f,-0.667587f), new Quaternion(0.541483f,-0.135775f,-0.345453f,0.754337f), new Quaternion(-0.202018f,-0.222466f,0.126181f,0.945397f)),
            new Pose(11, new Quaternion(-0.163484f,0.715791f,0.090547f,-0.672843f), new Quaternion(0.485524f,-0.173794f,-0.337152f,0.787649f), new Quaternion(-0.197794f,-0.210404f,0.138279f,0.947357f)),
            new Pose(12, new Quaternion(-0.170199f,0.706082f,0.088831f,-0.681608f), new Quaternion(0.443188f,-0.199455f,-0.323612f,0.811836f), new Quaternion(-0.203386f,-0.205093f,0.138909f,0.947246f)),
            new Pose(13, new Quaternion(-0.204714f,0.70959f,0.08074f,-0.669369f), new Quaternion(0.421936f,-0.191241f,-0.298077f,0.834594f), new Quaternion(-0.221811f,-0.23438f,0.069147f,0.943973f)),
            new Pose(14, new Quaternion(-0.214936f,0.719887f,0.09751f,-0.652731f), new Quaternion(0.424455f,-0.165207f,-0.279815f,0.845132f), new Quaternion(-0.229585f,-0.237112f,0.01927f,0.943767f)),
            new Pose(15, new Quaternion(-0.216401f,0.746255f,0.132111f,-0.615483f), new Quaternion(0.431805f,-0.135875f,-0.263537f,0.851839f), new Quaternion(-0.233678f,-0.206486f,0.000431f,0.950136f)),
            new Pose(16, new Quaternion(-0.197827f,0.762151f,0.177293f,-0.590387f), new Quaternion(0.46563f,-0.099553f,-0.259056f,0.840338f), new Quaternion(-0.227625f,-0.14395f,0.000194f,0.96305f)),
            new Pose(17, new Quaternion(-0.194442f,0.810106f,0.237756f,-0.499393f), new Quaternion(0.468503f,-0.036334f,-0.216127f,0.855847f), new Quaternion(-0.224277f,-0.00637f,0.001432f,0.974504f)),
            new Pose(18, new Quaternion(-0.176257f,0.855914f,0.321932f,-0.364286f), new Quaternion(0.4787f,0.045957f,-0.167422f,0.860642f), new Quaternion(-0.221071f,0.176342f,0.005635f,0.959166f)),
            new Pose(19, new Quaternion(-0.128394f,0.865096f,0.428243f,-0.227449f), new Quaternion(0.498647f,0.126178f,-0.123189f,0.848678f), new Quaternion(-0.221225f,0.353968f,0.009148f,0.90867f)),
            new Pose(20, new Quaternion(-0.052287f,0.827546f,0.548537f,-0.107428f), new Quaternion(0.47647f,0.19359f,-0.080238f,0.853851f), new Quaternion(-0.219805f,0.509633f,0.005727f,0.831822f)),
        };
        // The linked turn starts at the cross follow-through. Carry the hilt
        // under the opposing guard, keeping the elbow supple as the torso turns.
        // Clear the rising knee on the far side, then return to the regular
        // finisher at its original contact on age 16.
        static readonly Pose[] crossTurn =
        {
            // Keep the low hand-off, then raise the point over the guard
            // as the chest turns. Rejoin over the planted knee at age seven.
            new Pose(0, new Quaternion(-0.08738805f,0.85879140f,0.44921331f,-0.23032164f), new Quaternion(0.42890518f,0.12376226f,-0.11037975f,0.88799750f), new Quaternion(-0.20972122f,0.50651105f,0.09937754f,0.83041416f)),
            new Pose(1, new Quaternion(-0.12439416f,0.87221263f,0.38591161f,-0.27357532f), new Quaternion(0.34862929f,0.06872818f,-0.11449803f,0.92769837f), new Quaternion(-0.13007479f,0.54890428f,0.15797255f,0.81045007f)),
            new Pose(2, new Quaternion(-0.16217414f,0.88824097f,0.37089877f,-0.21716729f), new Quaternion(0.30068723f,0.10440744f,-0.08709430f,0.94398139f), new Quaternion(0.02219153f,0.58131587f,0.21075605f,0.78559613f)),
            new Pose(3, new Quaternion(-0.15333670f,0.90081175f,0.39360513f,-0.10050400f), new Quaternion(0.26878192f,0.18388234f,-0.05430763f,0.94392492f), new Quaternion(0.18303081f,0.59207325f,0.18185734f,0.76346375f)),
            new Pose(4, new Quaternion(-0.06879358f,0.87445560f,0.47451040f,0.07372063f), new Quaternion(0.17864422f,0.28073945f,-0.01817990f,0.94283673f), new Quaternion(0.24864828f,0.66980345f,0.07489514f,0.69564940f)),
            new Pose(5, new Quaternion(0.02475193f,0.79949842f,0.57195629f,0.18181207f), new Quaternion(0.19610838f,0.28065921f,-0.01956880f,0.93935561f), new Quaternion(0.26061096f,0.75667830f,0.00709441f,0.59955779f)),
            new Pose(6, new Quaternion(0.15081515f,0.66559109f,0.67127775f,0.28918762f), new Quaternion(0.21233939f,0.28194344f,-0.02067038f,0.93541040f), new Quaternion(0.25865505f,0.84189146f,-0.03603306f,0.47224777f)),
            new Pose(7, new Quaternion(0.13810575f,0.58709605f,0.74825638f,0.27632846f), new Quaternion(0.22776799f,0.26892089f,-0.02512787f,0.93550622f), new Quaternion(0.25421049f,0.83026614f,0.00188333f,0.49601575f)),
            new Pose(8, new Quaternion(0.06923965f,0.55174803f,0.79195383f,0.25216883f), new Quaternion(0.22149034f,0.26944147f,-0.02440797f,0.93688184f), new Quaternion(0.24729630f,0.78187183f,0.05844427f,0.56930242f)),
            new Pose(9, new Quaternion(-0.05648630f,0.52676646f,0.82215649f,0.20829090f), new Quaternion(0.26171659f,0.25373626f,-0.03251597f,0.93062616f), new Quaternion(0.21610608f,0.70950175f,0.13325219f,0.65738062f)),
            new Pose(10, new Quaternion(-0.17463687f,0.49081714f,0.83471499f,0.17846957f), new Quaternion(0.34693260f,0.24754158f,-0.04270699f,0.90362440f), new Quaternion(0.15891412f,0.64704752f,0.19602149f,0.71947994f)),
            new Pose(11, new Quaternion(-0.24341232f,0.45564511f,0.83564434f,0.18664542f), new Quaternion(0.41246366f,0.24520231f,-0.04842452f,0.87601633f), new Quaternion(0.10738771f,0.62453586f,0.22671097f,0.73961137f)),
            new Pose(12, new Quaternion(-0.26785716f,0.41456416f,0.84233991f,0.21645456f), new Quaternion(0.45108978f,0.24585412f,-0.04993899f,0.85649277f), new Quaternion(0.06738976f,0.62734009f,0.22548994f,0.74233235f)),
            new Pose(13, new Quaternion(-0.26707479f,0.39802784f,0.84790635f,0.22649439f), new Quaternion(0.45155653f,0.24422958f,-0.05081582f,0.85666001f), new Quaternion(0.03938940f,0.61109635f,0.22533685f,0.75778165f)),
            new Pose(14, new Quaternion(-0.25361646f,0.40153358f,0.84876448f,0.23248298f), new Quaternion(0.40882947f,0.24476492f,-0.04841416f,0.87784092f), new Quaternion(0.01252120f,0.58716673f,0.22835172f,0.77648821f)),
            new Pose(15, new Quaternion(-0.2403285f,0.4240767f,0.8350750f,0.2550506f), new Quaternion(0.3389586f,0.2493970f,-0.0412941f,0.9062025f), new Quaternion(-0.03431257f,0.57119945f,0.22287794f,0.78922700f)),
        };

        // The second swing tips the torso under the high shoulder. Guide
        // the display socket along its clavicle sphere without shifting the
        // blade. X/Y are the local rotation vector about X/Z in degrees.
        // Z is the elbow plane turn around the shoulder-to-wrist direction.
        static readonly Vector3[] shoulderArc =
        {
            // Linked Cross, ages 3 through 20. A freeze repeats the same key.
            new Vector3(-0.388f, 11.143f, 2.627f),
            new Vector3(-3.027f, 19.964f, 7.753f),
            new Vector3(-13.821f, 24.393f, 10.447f),
            new Vector3(-20.215f, 32.533f, 6.692f),
            new Vector3(-18.869f, 36.640f, -8.182f),
            new Vector3(-14.157f, 37.090f, -22.519f),
            new Vector3(-13.410f, 36.942f, -27.654f),
            new Vector3(-16.118f, 36.653f, -24.334f),
            new Vector3(-11.482f, 35.537f, -17.146f),
            new Vector3(-8.813f, 34.141f, -8.506f),
            new Vector3(-13.277f, 32.616f, -0.710f),
            new Vector3(-12.166f, 31.516f, 8.537f),
            new Vector3(-12.257f, 29.626f, 21.425f),
            new Vector3(-17.396f, 27.666f, 31.647f),
            new Vector3(-12.265f, 27.259f, 21.344f),
            new Vector3(-9.882f, 23.546f, 13.880f),
            new Vector3(1.143f, 21.592f, 13.800f),
            new Vector3(3.426f, 26.036f, 0.911f),
            // The next three keys let the shoulder rise into the finisher.
            new Vector3(-2.469f, 19.224f, -0.187f),
            new Vector3(-1.950f, 12.326f, 0.635f),
            new Vector3(-1.048f, 4.550f, 0.954f),
        };

        internal static Vector3 LinkedShoulder(bool nextCut, int age)
        {
            if (nextCut) return age >= 0 && age < 3 ? shoulderArc[18 + age] : Vector3.zero;
            if (age < 3 || age >= 25) return Vector3.zero;
            if (age <= 20) return shoulderArc[age - 3];
            // No third input. Ease out on the second cut's own recovery.
            return shoulderArc[17] * Mathf.SmoothStep(1f, 0f, (age - 20f) / 5f);
        }

        // Roll the grip about the guard-to-tip line as the left sleeve passes.
        // The second column distributes that turn along the radius and ulna.
        // Both columns are in degrees, indexed from the second strike's impact.
        static readonly Vector2[] linkedRoll =
        {
            new Vector2(0f, 0.476f),
            new Vector2(0f, 0.640f),
            new Vector2(-3f, 0.214f),
            new Vector2(-11f, -1.500f),
            new Vector2(-21f, -3.863f),
            new Vector2(-24f, -5.549f),
            new Vector2(-25f, -4.672f),
            new Vector2(-23f, -4.653f),
            new Vector2(-10f, 1.780f),
            // The last two forearm samples carry into the lift.
            new Vector2(0f, 2.390f),
            new Vector2(0f, 1.393f),
        };

        internal static Vector2 LinkedRoll(bool lift, int age)
        {
            if (lift) return age >= 0 && age < 2 ? linkedRoll[9 + age] : Vector2.zero;
            if (age < 12 || age > 22) return Vector2.zero;
            if (age <= 20) return linkedRoll[age - 12];
            return linkedRoll[8] * Mathf.SmoothStep(1f, 0f, (age - 20f) / 3f);
        }

        // Keep the free elbow ahead of the guard, then unwind through the lift.
        internal static float FreeElbowLead(int age)
        {
            return age switch
            {
                15 => .05f, 16 => .23f, 17 => .55f, 18 => .85f,
                19 => 1f, 20 => .60f, 21 => .18f, _ => 0f
            };
        }

        internal static Vector3 FreeShoulderArc(Vector3 socket, int age, float retract)
        {
            // Steer around the resting socket, retaining the clavicle length.
            float turn = age switch { 18 => 21f, 19 => 16f, 20 => 8f, _ => retract };
            float arc = age switch
            {
                16 => -3f, 17 => -10f, 18 => -28f, 19 => -66f, 20 => -46f, _ => 0f
            };
            return Quaternion.AngleAxis(arc, socket) * (Quaternion.AngleAxis(turn, Vector3.right) * socket);
        }

        // Eight authored joint samples for an already buffered three-cut
        // chain. Keep the palm ahead of the waist while the torso passes
        // behind it. Indices 0-1 are the recovery, 2-7 the following lift.
        static readonly Pose[] lowPass =
        {
            new Pose(19, new Quaternion(-0.26038945f,0.84690907f,0.41540975f,-0.20585698f), new Quaternion(0.30524984f,0.14440819f,-0.09395728f,0.93655797f), new Quaternion(-0.06501230f,0.28443287f,0.23593868f,0.92693273f)),
            new Pose(20, new Quaternion(-0.25161148f,0.84918061f,0.40590579f,-0.22544278f), new Quaternion(0.29260914f,0.04989801f,-0.11940535f,0.94743466f), new Quaternion(-0.15115901f,0.40729794f,0.18507523f,0.88147972f)),
            new Pose(0, new Quaternion(-0.24421301f,0.83022532f,0.36056738f,-0.34796132f), new Quaternion(0.32218366f,-0.02555677f,-0.11771936f,0.93898173f), new Quaternion(-0.21397515f,0.44325340f,0.10137503f,0.86456010f)),
            new Pose(1, new Quaternion(-0.21459563f,0.84784143f,0.33332826f,-0.35214470f), new Quaternion(0.37691654f,0.00895271f,-0.12217625f,0.91811042f), new Quaternion(-0.19562989f,0.48263254f,0.14903003f,0.84058600f)),
            new Pose(2, new Quaternion(-0.20449773f,0.88313842f,0.34810457f,-0.23889415f), new Quaternion(0.34588160f,0.10923502f,-0.08173165f,0.92830683f), new Quaternion(-0.01108754f,0.51420744f,0.20379391f,0.83302810f)),
            new Pose(3, new Quaternion(-0.16799511f,0.90748108f,0.37142461f,-0.10148642f), new Quaternion(0.24716244f,0.17505740f,-0.07104556f,0.95037791f), new Quaternion(0.16841920f,0.56359852f,0.16145427f,0.79241668f)),
            new Pose(4, new Quaternion(-0.07097785f,0.89101832f,0.44355627f,0.06562257f), new Quaternion(0.16922896f,0.27946295f,-0.06550974f,0.94285232f), new Quaternion(0.21617012f,0.66847432f,0.03438885f,0.71079531f)),
            new Pose(5, new Quaternion(0.04547140f,0.80439639f,0.55952593f,0.19444672f), new Quaternion(0.17559952f,0.27936098f,-0.04819425f,0.94276167f), new Quaternion(0.25687856f,0.77412089f,-0.00964311f,0.57849569f)),
        };

        static readonly Vector2[] lowPassSocket =
        {
            new Vector2(-7.24005f, 26.77164f),
            new Vector2(-11.06852f, 23.88074f),
            new Vector2(-12.79347f, 15.94998f),
            new Vector2(-4.74033f, 5.62247f),
            new Vector2(-0.66611f, 3.65093f),
            new Vector2(-3.22195f, 2.52456f),
            new Vector2(-4.32953f, 1.20174f),
            new Vector2(-0.85008f, -0.98788f),
        };

        internal static bool TryLowPass(bool lifting, int age, out Pose pose, out Vector2 socket)
        {
            int i = lifting ? age + 2 : age - 19;
            if (age >= 0 && i >= 0 && i < (lifting ? lowPass.Length : 2))
            {
                pose = lowPass[i];
                socket = lowPassSocket[i];
                return true;
            }
            pose = default;
            socket = default;
            return false;
        }

        internal static int TurnTicks => crossTurn.Length;

        internal static Pose TurnFromCross(Pose origin, int age)
        {
            var pose = crossTurn[age];
            if (age >= 5) return pose;
            // The input buffer can catch a slightly different exit pose. Fade
            // only that offset, preserving the shaped path of all three joints.
            var exit = Sample(MoveId.Cross, 20, 0f, 0f, 0f);
            float keep = Mathf.SmoothStep(1f, 0f, (age + 1f) / 6f);
            Quaternion Carry(Quaternion from, Quaternion reference, Quaternion target) =>
                Quaternion.Slerp(Quaternion.identity, from * Quaternion.Inverse(reference), keep) * target;
            return new Pose(age, Carry(origin.arm, exit.arm, pose.arm),
                Carry(origin.elbow, exit.elbow, pose.elbow), Carry(origin.wrist, exit.wrist, pose.wrist));
        }

        static readonly Pose[] finish =
        {
            new Pose(0, new Quaternion(0.112463f,-0.514723f,-0.000876f,0.849948f), new Quaternion(0.359455f,-0.117082f,-0.205221f,0.902756f), new Quaternion(-0.20301f,-0.121302f,0.088751f,0.967572f)),
            new Pose(1, new Quaternion(0.065167f,-0.668158f,-0.007734f,0.74112f), new Quaternion(0.358836f,-0.018919f,-0.156111f,0.920059f), new Quaternion(-0.190842f,-0.003083f,0.084738f,0.977952f)),
            new Pose(2, new Quaternion(-0.026976f,0.850572f,0.005559f,-0.525136f), new Quaternion(0.411878f,0.091842f,-0.121973f,0.898356f), new Quaternion(-0.184531f,0.127465f,0.060042f,0.972675f)),
            new Pose(3, new Quaternion(-0.033285f,0.936594f,0.051645f,-0.344987f), new Quaternion(0.515451f,0.156261f,-0.107144f,0.835711f), new Quaternion(-0.169268f,0.248371f,0.051194f,0.952386f)),
            new Pose(4, new Quaternion(-0.091282f,0.942138f,0.171731f,-0.273042f), new Quaternion(0.616147f,0.178921f,-0.098659f,0.760669f), new Quaternion(-0.13577f,0.362563f,0.073609f,0.919074f)),
            // Fold the elbow toward the trailing hip before the lift.
            // Age five is also the target for the linked entry. Rejoin the
            // original wind-up at fourteen, two ticks ahead of impact.
            new Pose(5, new Quaternion(0.0420814f,0.9475341f,0.2928353f,-0.1210610f), new Quaternion(0.6768540f,0.1532466f,-0.1211619f,0.7097211f), new Quaternion(-0.0047819f,0.4197717f,0.0685487f,0.9050248f)),
            new Pose(6, new Quaternion(-0.0475898f,0.9480437f,0.3107634f,0.0487277f), new Quaternion(0.7266830f,0.1396074f,-0.1330865f,0.6593403f), new Quaternion(0.0490441f,0.4774568f,-0.0239305f,0.8769589f)),
            new Pose(7, new Quaternion(-0.1235358f,0.9466041f,0.2797366f,0.1021128f), new Quaternion(0.7365941f,0.1351472f,-0.1372939f,0.6483169f), new Quaternion(0.0472148f,0.4848119f,-0.0566016f,0.8715070f)),
            new Pose(8, new Quaternion(-0.1198253f,0.9606416f,0.2501409f,0.0154619f), new Quaternion(0.7371199f,0.1359419f,-0.1363626f,0.6477493f), new Quaternion(0.0011799f,0.4953308f,-0.0328762f,0.8680813f)),
            new Pose(9, new Quaternion(-0.1561643f,0.9426639f,0.2857905f,-0.0729470f), new Quaternion(0.7359753f,0.1447603f,-0.1266152f,0.6491174f), new Quaternion(-0.1031812f,0.5132786f,0.0036964f,0.8519889f)),
            new Pose(10, new Quaternion(-0.2166257f,0.9131809f,0.3341197f,-0.0868209f), new Quaternion(0.7005943f,0.1610246f,-0.1125431f,0.6859831f), new Quaternion(-0.1534973f,0.5260229f,0.0260346f,0.8360985f)),
            new Pose(11, new Quaternion(-0.2814129f,0.8737449f,0.3857353f,-0.0926555f), new Quaternion(0.6555944f,0.1754280f,-0.1011985f,0.7274475f), new Quaternion(-0.2052940f,0.5326237f,0.0499811f,0.8195537f)),
            new Pose(12, new Quaternion(-0.3316966f,0.8305964f,0.4461858f,0.0317056f), new Quaternion(0.5735270f,0.1995440f,-0.0822566f,0.7902422f), new Quaternion(-0.1950394f,0.5518674f,0.0459683f,0.8094992f)),
            // Ease the cutting edge into depth over the same grip. The
            // hand leads by 1.7 degrees at contact, unwinding by age 20.
            new Pose(13, new Quaternion(-0.3419652f,0.7567479f,0.5335137f,0.1604856f), new Quaternion(0.4758177f,0.2227968f,-0.0636606f,0.8484730f), new Quaternion(-0.16869809f,0.57167194f,0.06483720f,0.80033011f)),
            new Pose(14, new Quaternion(-0.315469f,0.64503f,0.640554f,0.272224f), new Quaternion(0.371004f,0.249785f,-0.043662f,0.89334f), new Quaternion(-0.14383728f,0.58988694f,0.10654952f,0.78739535f)),
            new Pose(15, new Quaternion(-0.272462f,0.523318f,0.742872f,0.316296f), new Quaternion(0.289276f,0.260214f,-0.033215f,0.9206f), new Quaternion(-0.13483268f,0.58770763f,0.15344178f,0.78286366f)),
            new Pose(16, new Quaternion(-0.225872f,0.444714f,0.807857f,0.313971f), new Quaternion(0.249366f,0.262696f,-0.028794f,0.931654f), new Quaternion(-0.14906442f,0.58218255f,0.17253780f,0.78043192f)),
            new Pose(17, new Quaternion(-0.227601f,0.40794f,0.825711f,0.316203f), new Quaternion(0.251964f,0.263157f,-0.028917f,0.93082f), new Quaternion(-0.16048803f,0.58177122f,0.18170832f,0.77638131f)),
            new Pose(18, new Quaternion(-0.240531f,0.414292f,0.814944f,0.326148f), new Quaternion(0.254124f,0.263352f,-0.029068f,0.930173f), new Quaternion(-0.17386360f,0.58088421f,0.19263079f,0.77151692f)),
            new Pose(19, new Quaternion(-0.268168f,0.450853f,0.770619f,0.361889f), new Quaternion(0.270014f,0.261925f,-0.030955f,0.926029f), new Quaternion(-0.16779391f,0.57879863f,0.19298742f,0.77433404f)),
            new Pose(20, new Quaternion(-0.277226f,0.507064f,0.715088f,0.393294f), new Quaternion(0.293524f,0.259341f,-0.033869f,0.919477f), new Quaternion(-0.150496f,0.573101f,0.193355f,0.781997f)),
            new Pose(21, new Quaternion(-0.269294f,0.568228f,0.656905f,0.416021f), new Quaternion(0.318133f,0.256772f,-0.036847f,0.911867f), new Quaternion(-0.136668f,0.564823f,0.198668f,0.789194f)),
            new Pose(22, new Quaternion(-0.249528f,0.63328f,0.602402f,0.416898f), new Quaternion(0.34237f,0.251793f,-0.040666f,0.904284f), new Quaternion(-0.112766f,0.555837f,0.200179f,0.79891f)),
            new Pose(23, new Quaternion(-0.222792f,0.692389f,0.550446f,0.409841f), new Quaternion(0.363882f,0.246936f,-0.044305f,0.897023f), new Quaternion(-0.092427f,0.545702f,0.204299f,0.807421f)),
            new Pose(24, new Quaternion(-0.191784f,0.745115f,0.500788f,0.396527f), new Quaternion(0.383023f,0.242328f,-0.047735f,0.890108f), new Quaternion(-0.074747f,0.535171f,0.210408f,0.814698f)),
            new Pose(25, new Quaternion(-0.155957f,0.795686f,0.448964f,0.37549f), new Quaternion(0.39523f,0.237382f,-0.050864f,0.885921f), new Quaternion(-0.062743f,0.524667f,0.206237f,0.823562f)),
            new Pose(27, new Quaternion(-0.152105f,0.835167f,0.419748f,0.321203f), new Quaternion(0.349879f,0.24218f,-0.045028f,0.903828f), new Quaternion(-0.100252f,0.524009f,0.197002f,0.822529f)),
            new Pose(30, new Quaternion(-0.149461f,0.861431f,0.36427f,0.32079f), new Quaternion(0.268904f,0.249125f,-0.034607f,0.929747f), new Quaternion(-0.103279f,0.524341f,0.192325f,0.82305f)),
            new Pose(33, new Quaternion(-0.154584f,0.868745f,0.34359f,0.321452f), new Quaternion(0.233465f,0.251546f,-0.030046f,0.938784f), new Quaternion(-0.103103f,0.524322f,0.192596f,0.823021f)),
            new Pose(36, new Quaternion(-0.158555f,0.87435f,0.338999f,0.308952f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.104808f,0.524502f,0.18996f,0.823303f)),
            new Pose(39, new Quaternion(-0.163508f,0.883422f,0.333072f,0.286172f), new Quaternion(0.231456f,0.249181f,-0.03041f,0.9399f), new Quaternion(-0.109113f,0.524933f,0.183298f,0.823979f)),
            new Pose(42, new Quaternion(-0.168073f,0.897177f,0.326922f,0.244841f), new Quaternion(0.231016f,0.23624f,-0.033588f,0.943236f), new Quaternion(-0.115925f,0.525544f,0.172742f,0.824939f)),
            new Pose(45, new Quaternion(-0.180139f,0.902313f,0.335991f,0.201223f), new Quaternion(0.230863f,0.232f,-0.034626f,0.944288f), new Quaternion(-0.121324f,0.525968f,0.164361f,0.825605f)),
            new Pose(48, new Quaternion(-0.192575f,0.904005f,0.34629f,0.160543f), new Quaternion(0.231163f,0.240414f,-0.032565f,0.942181f), new Quaternion(-0.126758f,0.526341f,0.155914f,0.826189f)),
            new Pose(51, new Quaternion(-0.207527f,0.909309f,0.345223f,0.104453f), new Quaternion(0.231272f,0.243608f,-0.031781f,0.94136f), new Quaternion(-0.130904f,0.526588f,0.149462f,0.826578f)),
            new Pose(52, new Quaternion(-0.212542f,0.910545f,0.344337f,0.084653f), new Quaternion(0.231283f,0.243944f,-0.031698f,0.941273f), new Quaternion(-0.131626f,0.526628f,0.148337f,0.82664f)),
        };
        static readonly Pose[] kick =
        {
            new Pose(0, new Quaternion(0.288467f,-0.545849f,-0.029972f,0.78609f), new Quaternion(0.238182f,0.070517f,-0.078108f,0.965503f), new Quaternion(-0.208697f,-0.299933f,0.06354f,0.928681f)),
            new Pose(1, new Quaternion(0.290183f,-0.522407f,0.137791f,0.789873f), new Quaternion(0.221062f,0.060847f,-0.075022f,0.970464f), new Quaternion(-0.219614f,-0.34356f,0.042997f,0.912079f)),
            new Pose(2, new Quaternion(0.274212f,-0.466502f,0.248046f,0.803528f), new Quaternion(0.220339f,0.051625f,-0.077119f,0.970999f), new Quaternion(-0.224145f,-0.383445f,0.039951f,0.89506f)),
            new Pose(3, new Quaternion(0.230993f,-0.38199f,0.320168f,0.835595f), new Quaternion(0.219535f,0.041641f,-0.07938f,0.971478f), new Quaternion(-0.229378f,-0.428041f,0.035766f,0.873434f)),
            new Pose(4, new Quaternion(0.183921f,-0.308211f,0.381499f,0.851844f), new Quaternion(0.219035f,0.035574f,-0.080749f,0.971719f), new Quaternion(-0.232316f,-0.471346f,0.02678f,0.850379f)),
            // As the kicking hip rolls up, keep the glove clear of the side
            // plates. Bend the elbow before the leg descends, following the
            // same grip out of hit stop and into the planted recovery.
            new Pose(5, new Quaternion(0.09160862f,-0.25271953f,0.46779821f,0.84196528f), new Quaternion(0.30422529f,-0.01476317f,-0.13470764f,0.94291191f), new Quaternion(-0.22756409f,-0.53097353f,-0.04184946f,0.81518729f)),
            new Pose(6, new Quaternion(0.01747859f,-0.20730210f,0.54050607f,0.81521379f), new Quaternion(0.37006665f,-0.04654243f,-0.17712460f,0.91077514f), new Quaternion(-0.21446247f,-0.57329504f,-0.10003067f,0.78443133f)),
            new Pose(7, new Quaternion(-0.02858315f,-0.16745315f,0.59685190f,0.78416214f), new Quaternion(0.40822772f,-0.06983289f,-0.20781681f,0.88616346f), new Quaternion(-0.20239799f,-0.60518824f,-0.13271743f,0.75839853f)),
            new Pose(8, new Quaternion(-0.05165909f,-0.12202337f,0.63941409f,0.75735808f), new Quaternion(0.41828420f,-0.09709237f,-0.22880309f,0.87364783f), new Quaternion(-0.19691251f,-0.62701119f,-0.14418746f,0.73979214f)),
            new Pose(9, new Quaternion(-0.05976502f,-0.06598763f,0.67054856f,0.73650418f), new Quaternion(0.40209367f,-0.13351909f,-0.24021847f,0.87337759f), new Quaternion(-0.19630657f,-0.63568697f,-0.14604247f,0.73214575f)),
            new Pose(10, new Quaternion(-0.06063970f,-0.00059184f,0.69161130f,0.71971959f), new Quaternion(0.36778212f,-0.17824988f,-0.24365677f,0.87954231f), new Quaternion(-0.19703690f,-0.63986578f,-0.14594066f,0.72831968f)),
            new Pose(11, new Quaternion(-0.06141211f,0.06832273f,0.70469809f,0.70353476f), new Quaternion(0.33194621f,-0.21672706f,-0.24031904f,0.88605184f), new Quaternion(-0.19668307f,-0.65164385f,-0.14731104f,0.71761794f)),
            new Pose(12, new Quaternion(-0.06323311f,0.13190375f,0.71192506f,0.68685201f), new Quaternion(0.30621673f,-0.23539017f,-0.23119446f,0.89295683f), new Quaternion(-0.19532463f,-0.67300222f,-0.14964905f,0.69751090f)),
            new Pose(13, new Quaternion(-0.06469749f,0.18291428f,0.71585570f,0.67075123f), new Quaternion(0.28971272f,-0.24087273f,-0.22084862f,0.89959588f), new Quaternion(-0.19335961f,-0.69603279f,-0.15236456f,0.67448904f)),
            new Pose(14, new Quaternion(-0.06413227f,0.21632528f,0.71831250f,0.65811669f), new Quaternion(0.27975235f,-0.24240977f,-0.21344144f,0.90411221f), new Quaternion(-0.19127239f,-0.71411201f,-0.15499546f,0.65531314f)),
            new Pose(15, new Quaternion(-0.05827850f,0.22594546f,0.72044171f,0.65308193f), new Quaternion(0.27629779f,-0.24283833f,-0.21081019f,0.90567551f), new Quaternion(-0.18986367f,-0.72353656f,-0.15664347f,0.64491043f)),
            new Pose(16, new Quaternion(-0.04406418f,0.21245564f,0.72393341f,0.65485981f), new Quaternion(0.27660535f,-0.24280252f,-0.21104560f,0.90553640f), new Quaternion(-0.18892358f,-0.72607775f,-0.15773839f,0.64205730f)),
            new Pose(17, new Quaternion(-0.01393052f,0.17099920f,0.72950038f,0.66211360f), new Quaternion(0.27747974f,-0.24268881f,-0.21170899f,0.90514443f), new Quaternion(-0.18890205f,-0.72104795f,-0.15785687f,0.64767822f)),
            new Pose(18, new Quaternion(0.03884260f,0.10085689f,0.73369955f,0.67082346f), new Quaternion(0.27607519f,-0.24262180f,-0.21051944f,0.90586904f), new Quaternion(-0.19106341f,-0.70557843f,-0.15541435f,0.66445483f)),
            new Pose(19, new Quaternion(0.10730362f,0.01382723f,0.72936052f,0.67552052f), new Quaternion(0.27392779f,-0.24114243f,-0.20800197f,0.90749605f), new Quaternion(-0.19553850f,-0.67919107f,-0.14980873f,0.69139101f)),
            new Pose(20, new Quaternion(0.16714498f,-0.06514192f,0.71432995f,0.67642576f), new Quaternion(0.27599540f,-0.23512132f,-0.20659956f,0.90876902f), new Quaternion(-0.20071772f,-0.64993500f,-0.14235298f,0.71904973f)),
            new Pose(21, new Quaternion(0.19453933f,-0.11515470f,0.69535487f,0.68218432f), new Quaternion(0.28578740f,-0.22270457f,-0.20795250f,0.90856150f), new Quaternion(-0.20538272f,-0.62994385f,-0.13412902f,0.73688404f)),
            new Pose(22, new Quaternion(0.18248610f,-0.13521008f,0.67860527f,0.69850694f), new Quaternion(0.30572532f,-0.20482984f,-0.21357700f,0.90496499f), new Quaternion(-0.20826064f,-0.62578037f,-0.12658294f,0.74094749f)),
            new Pose(23, new Quaternion(0.14316047f,-0.14245026f,0.66322562f,0.72065580f), new Quaternion(0.33835386f,-0.18304108f,-0.22522218f,0.89514669f), new Quaternion(-0.20667248f,-0.63576421f,-0.12385598f,0.73331443f)),
            new Pose(24, new Quaternion(0.10487212f,-0.15794600f,0.64401391f,0.74114842f), new Quaternion(0.37859864f,-0.16003541f,-0.24049061f,0.87932702f), new Quaternion(-0.20070280f,-0.65038713f,-0.12756470f,0.72141681f)),
            new Pose(25, new Quaternion(0.09287225f,-0.19030599f,0.61644507f,0.75838898f), new Quaternion(0.41410337f,-0.14011157f,-0.25315396f,0.86301809f), new Quaternion(-0.19516581f,-0.65806973f,-0.13267809f,0.71501823f)),
            new Pose(26, new Quaternion(0.10524761f,-0.23295852f,0.58046403f,0.77312016f), new Quaternion(0.44074652f,-0.12414090f,-0.26111988f,0.84979288f), new Quaternion(-0.19268387f,-0.65680369f,-0.13532277f,0.71635856f)),
            new Pose(27, new Quaternion(0.12379696f,-0.25035650f,0.52986060f,0.80077692f), new Quaternion(0.43976062f,-0.10283253f,-0.24546746f,0.85777724f), new Quaternion(-0.19557471f,-0.64614031f,-0.13061464f,0.72608060f)),
            new Pose(28, new Quaternion(0.13216089f,-0.24378468f,0.47457820f,0.83539096f), new Quaternion(0.40954717f,-0.06738671f,-0.20581745f,0.88621066f), new Quaternion(-0.19993271f,-0.63128240f,-0.12240291f,0.73927463f)),
            new Pose(29, new Quaternion(0.16396544f,-0.24850727f,0.40103786f,0.86633025f), new Quaternion(0.34779869f,-0.01729258f,-0.15053549f,0.92524381f), new Quaternion(-0.20594993f,-0.60733735f,-0.11030036f,0.75931535f)),
            new Pose(30, new Quaternion(0.22096203f,-0.27759671f,0.31753892f,0.87936618f), new Quaternion(0.26908905f,0.04393282f,-0.09637788f,0.95727337f), new Quaternion(-0.21080918f,-0.57777262f,-0.09833856f,0.78234763f)),
            new Pose(31, new Quaternion(0.26608854f,-0.32992304f,0.24763543f,0.87122005f), new Quaternion(0.22675162f,0.10805886f,-0.06480213f,0.96576792f), new Quaternion(-0.21387019f,-0.55392280f,-0.08586205f,0.80003549f)),
            new Pose(32, new Quaternion(0.28290680f,-0.35248267f,0.21413510f,0.86594796f), new Quaternion(0.22494637f,0.13074261f,-0.05862755f,0.96377814f), new Quaternion(-0.21151297f,-0.55801857f,-0.08974461f,0.79738538f)),
            new Pose(33, new Quaternion(0.28768128f,-0.36240516f,0.20754066f,0.86187520f), new Quaternion(0.21664825f,0.14445045f,-0.05326032f,0.96403368f), new Quaternion(-0.20456193f,-0.56958135f,-0.12119887f,0.78679243f)),
            new Pose(35, new Quaternion(0.32725129f,-0.39317785f,0.14005601f,0.84776299f), new Quaternion(0.23223987f,0.15993166f,-0.05299929f,0.95795489f), new Quaternion(-0.19014093f,-0.57450644f,-0.11685437f,0.78748577f)),
        };
        static readonly Pose[] kickF =
        {
            new Pose(0, new Quaternion(0.140607f,-0.618572f,0.01724f,0.772853f), new Quaternion(0.209342f,-0.066686f,-0.103308f,0.970081f), new Quaternion(-0.192593f,-0.086755f,0.011956f,0.977363f)),
            new Pose(1, new Quaternion(0.02682f,0.798032f,0.013303f,-0.601871f), new Quaternion(0.300818f,0.036712f,-0.110157f,0.946586f), new Quaternion(-0.191281f,0.031575f,-0.01193f,0.980955f)),
            new Pose(2, new Quaternion(-0.007129f,0.889135f,0.135976f,-0.436919f), new Quaternion(0.347127f,0.139386f,-0.084944f,0.923503f), new Quaternion(-0.189153f,0.15455f,0.0255f,0.969374f)),
            new Pose(3, new Quaternion(-0.091397f,0.907836f,0.192257f,-0.361272f), new Quaternion(0.309903f,0.184537f,-0.060904f,0.930697f), new Quaternion(-0.178279f,0.253007f,0.071906f,0.948174f)),
            new Pose(4, new Quaternion(-0.140566f,0.9169f,0.23679f,-0.288904f), new Quaternion(0.27205f,0.212329f,-0.045874f,0.937444f), new Quaternion(-0.163135f,0.342923f,0.108409f,0.918716f)),
            new Pose(5, new Quaternion(-0.160856f,0.921376f,0.26655f,-0.232685f), new Quaternion(0.248051f,0.226431f,-0.038424f,0.941129f), new Quaternion(-0.148502f,0.41569f,0.132548f,0.887457f)),
            new Pose(6, new Quaternion(-0.17164f,0.925485f,0.27835f,-0.19115f), new Quaternion(0.23483f,0.233735f,-0.034721f,0.942877f), new Quaternion(-0.138499f,0.470164f,0.14417f,0.859639f)),
            new Pose(9, new Quaternion(-0.206282f,0.937744f,0.207546f,-0.187104f), new Quaternion(0.230663f,0.226643f,-0.035934f,0.945588f), new Quaternion(-0.153257f,0.525598f,0.114605f,0.82893f)),
            new Pose(12, new Quaternion(-0.308321f,0.91001f,0.114097f,-0.252589f), new Quaternion(0.229965f,0.209267f,-0.040158f,0.949584f), new Quaternion(-0.198001f,0.52236f,0.043451f,0.82828f)),
            new Pose(13, new Quaternion(-0.333846f,0.898358f,0.096286f,-0.268756f), new Quaternion(0.2301f,0.212484f,-0.039378f,0.94887f), new Quaternion(-0.211597f,0.521873f,0.021776f,0.826076f)),
            new Pose(14, new Quaternion(-0.353399f,0.89265f,0.075192f,-0.269504f), new Quaternion(0.230469f,0.221624f,-0.037157f,0.946777f), new Quaternion(-0.223608f,0.523692f,0.003302f,0.822031f)),
            new Pose(15, new Quaternion(-0.362939f,0.890981f,0.048791f,-0.268416f), new Quaternion(0.230486f,0.222054f,-0.037053f,0.946676f), new Quaternion(-0.230991f,0.522749f,-0.008497f,0.820551f)),
            new Pose(16, new Quaternion(-0.360135f,0.886932f,0.0343f,-0.28719f), new Quaternion(0.229888f,0.207455f,-0.040596f,0.949982f), new Quaternion(-0.23119f,0.515944f,-0.010849f,0.824764f)),
            new Pose(17, new Quaternion(-0.344691f,0.881486f,0.039385f,-0.320342f), new Quaternion(0.228887f,0.185414f,-0.045906f,0.954529f), new Quaternion(-0.225887f,0.504777f,-0.005532f,0.833153f)),
            new Pose(18, new Quaternion(-0.333191f,0.883379f,0.045568f,-0.32642f), new Quaternion(0.228458f,0.176684f,-0.047995f,0.956183f), new Quaternion(-0.223209f,0.503321f,-0.001515f,0.834771f)),
            new Pose(19, new Quaternion(-0.324585f,0.8896f,0.053581f,-0.316837f), new Quaternion(0.228477f,0.177066f,-0.047904f,0.956112f), new Quaternion(-0.220233f,0.508138f,0.004649f,0.832629f)),
            new Pose(21, new Quaternion(-0.307286f,0.905167f,0.083919f,-0.281435f), new Quaternion(0.228992f,0.187608f,-0.045379f,0.9541f), new Quaternion(-0.199259f,0.519676f,0.041019f,0.82979f)),
            new Pose(24, new Quaternion(-0.278073f,0.918785f,0.16183f,-0.228739f), new Quaternion(0.230328f,0.218064f,-0.038023f,0.947603f), new Quaternion(-0.144545f,0.527177f,0.128181f,0.827503f)),
            new Pose(27, new Quaternion(-0.22551f,0.920585f,0.241097f,-0.208664f), new Quaternion(0.230796f,0.230172f,-0.035073f,0.944735f), new Quaternion(-0.113604f,0.525346f,0.17634f,0.824627f)),
            new Pose(30, new Quaternion(-0.187951f,0.910426f,0.273815f,-0.246625f), new Quaternion(0.230068f,0.211703f,-0.039567f,0.949044f), new Quaternion(-0.113908f,0.499843f,0.181041f,0.839289f)),
            new Pose(33, new Quaternion(-0.181842f,0.882791f,0.241312f,-0.359696f), new Quaternion(0.229431f,0.197061f,-0.043106f,0.952192f), new Quaternion(-0.138451f,0.38861f,0.159714f,0.896831f)),
            new Pose(34, new Quaternion(-0.180558f,0.862893f,0.223279f,-0.415885f), new Quaternion(0.229082f,0.189511f,-0.044922f,0.953724f), new Quaternion(-0.147981f,0.331103f,0.151432f,0.919533f)),
            new Pose(35, new Quaternion(-0.180441f,0.834566f,0.202479f,-0.479523f), new Quaternion(0.228594f,0.179407f,-0.047344f,0.955676f), new Quaternion(-0.157747f,0.264392f,0.142856f,0.94064f)),
            new Pose(36, new Quaternion(-0.181192f,0.797809f,0.177386f,-0.546996f), new Quaternion(0.227954f,0.166872f,-0.050335f,0.957944f), new Quaternion(-0.167772f,0.190019f,0.133295f,0.958112f)),
            new Pose(37, new Quaternion(-0.181745f,0.754464f,0.14864f,-0.612911f), new Quaternion(0.22722f,0.153312f,-0.053553f,0.960208f), new Quaternion(-0.177865f,0.11108f,0.121096f,0.970238f)),
            new Pose(38, new Quaternion(-0.18572f,0.707191f,0.122848f,-0.671042f), new Quaternion(0.226541f,0.141444f,-0.056354f,0.962028f), new Quaternion(-0.186848f,0.033898f,0.107786f,0.975869f)),
            new Pose(39, new Quaternion(0.192219f,-0.660644f,-0.09901f,0.718887f), new Quaternion(0.225977f,0.131986f,-0.058577f,0.963371f), new Quaternion(-0.194225f,-0.037578f,0.093611f,0.975757f)),
            new Pose(42, new Quaternion(0.214458f,-0.552463f,-0.036729f,0.804639f), new Quaternion(0.224786f,0.113084f,-0.062994f,0.965772f), new Quaternion(-0.205234f,-0.203129f,0.049134f,0.95614f)),
            new Pose(45, new Quaternion(0.230363f,-0.518418f,-0.006327f,0.82349f), new Quaternion(0.224518f,0.109017f,-0.063939f,0.966239f), new Quaternion(-0.204624f,-0.285636f,0.017456f,0.936075f)),
            new Pose(48, new Quaternion(0.237883f,-0.547672f,-0.009089f,0.802112f), new Quaternion(0.225126f,0.118355f,-0.061765f,0.96514f), new Quaternion(-0.201756f,-0.307064f,0.002921f,0.930053f)),
            new Pose(51, new Quaternion(0.246989f,-0.5936f,-0.026865f,0.76545f), new Quaternion(0.226026f,0.132796f,-0.058387f,0.963259f), new Quaternion(-0.200704f,-0.308012f,-0.000499f,0.929971f)),
            new Pose(52, new Quaternion(0.249844f,-0.61209f,-0.036233f,0.749407f), new Quaternion(0.226448f,0.139857f,-0.056728f,0.96226f), new Quaternion(-0.200298f,-0.30445f,-0.000985f,0.93123f)),
        };
        static readonly Pose[] kickU =
        {
            new Pose(0, new Quaternion(0.339294f,-0.455165f,-0.001403f,0.823227f), new Quaternion(0.235638f,0.15369f,-0.055352f,0.958014f), new Quaternion(-0.219337f,-0.473418f,0.009299f,0.853042f)),
            new Pose(1, new Quaternion(0.273195f,-0.383702f,0.159747f,0.867535f), new Quaternion(0.224516f,0.108982f,-0.063948f,0.966243f), new Quaternion(-0.219498f,-0.525492f,-0.010186f,0.821934f)),
            new Pose(2, new Quaternion(0.19586f,-0.318456f,0.261697f,0.889797f), new Quaternion(0.222676f,0.082417f,-0.070087f,0.968871f), new Quaternion(-0.217714f,-0.559409f,-0.021018f,0.799513f)),
            new Pose(3, new Quaternion(0.153518f,-0.26967f,0.298122f,0.902681f), new Quaternion(0.22237f,0.078212f,-0.071052f,0.969219f), new Quaternion(-0.220191f,-0.57124f,-0.020376f,0.790434f)),
            new Pose(6, new Quaternion(0.067511f,-0.164818f,0.364155f,0.914149f), new Quaternion(0.221421f,0.065521f,-0.073956f,0.97016f), new Quaternion(-0.223985f,-0.579618f,-0.017309f,0.783309f)),
            new Pose(9, new Quaternion(0.015597f,-0.117898f,0.386041f,0.914784f), new Quaternion(0.21794f,0.022624f,-0.08366f,0.972107f), new Quaternion(-0.227196f,-0.579217f,-0.012897f,0.782767f)),
            new Pose(10, new Quaternion(0.003835f,-0.105795f,0.39124f,0.914179f), new Quaternion(0.215951f,0.000187f,-0.088667f,0.97237f), new Quaternion(-0.228369f,-0.579066f,-0.011284f,0.782562f)),
            new Pose(11, new Quaternion(-0.002595f,-0.08927f,0.408633f,0.908319f), new Quaternion(0.213294f,-0.02796f,-0.094881f,0.971968f), new Quaternion(-0.230522f,-0.578781f,-0.008323f,0.782178f)),
            new Pose(12, new Quaternion(-0.00706f,-0.083049f,0.435734f,0.896208f), new Quaternion(0.211318f,-0.047748f,-0.099205f,0.971197f), new Quaternion(-0.232654f,-0.578492f,-0.005389f,0.781787f)),
            new Pose(13, new Quaternion(-0.012168f,-0.09872f,0.477894f,0.872768f), new Quaternion(0.211087f,-0.050006f,-0.099696f,0.971083f), new Quaternion(-0.232906f,-0.578457f,-0.005043f,0.78174f)),
            new Pose(14, new Quaternion(-0.003602f,-0.12885f,0.519573f,0.844647f), new Quaternion(0.21302f,-0.030758f,-0.095494f,0.971883f), new Quaternion(-0.23082f,-0.578741f,-0.007913f,0.782124f)),
            new Pose(15, new Quaternion(0.042654f,-0.162691f,0.557945f,0.812656f), new Quaternion(0.216277f,0.003778f,-0.087869f,0.972363f), new Quaternion(-0.225152f,-0.574676f,-0.014454f,0.786667f)),
            new Pose(16, new Quaternion(0.117169f,-0.198324f,0.580867f,0.780726f), new Quaternion(0.219853f,0.045553f,-0.078495f,0.971302f), new Quaternion(-0.210379f,-0.55984f,-0.031582f,0.800826f)),
            new Pose(17, new Quaternion(0.195964f,-0.266653f,0.572515f,0.750147f), new Quaternion(0.223685f,0.096697f,-0.066795f,0.96755f), new Quaternion(-0.183191f,-0.529357f,-0.067693f,0.825615f)),
            new Pose(18, new Quaternion(0.243923f,-0.325823f,0.551139f,0.728414f), new Quaternion(0.225781f,0.128784f,-0.059328f,0.963804f), new Quaternion(-0.152333f,-0.508315f,-0.116783f,0.839507f)),
            new Pose(21, new Quaternion(0.145848f,-0.264691f,0.61879f,0.725097f), new Quaternion(0.22267f,0.082339f,-0.070105f,0.968878f), new Quaternion(-0.082261f,-0.558227f,-0.214264f,0.797312f)),
            new Pose(24, new Quaternion(0.104265f,-0.213347f,0.648507f,0.723222f), new Quaternion(0.219301f,0.038787f,-0.080024f,0.971596f), new Quaternion(-0.072983f,-0.576743f,-0.221637f,0.782891f)),
            new Pose(25, new Quaternion(0.147539f,-0.258956f,0.625392f,0.721151f), new Quaternion(0.219747f,0.044245f,-0.078791f,0.971363f), new Quaternion(-0.081888f,-0.550353f,-0.216904f,0.802096f)),
            new Pose(26, new Quaternion(0.205363f,-0.327298f,0.583576f,0.714242f), new Quaternion(0.220888f,0.058597f,-0.075534f,0.970603f), new Quaternion(-0.095977f,-0.502202f,-0.209377f,0.833513f)),
            new Pose(27, new Quaternion(0.248159f,-0.394072f,0.5389f,0.701934f), new Quaternion(0.221576f,0.067558f,-0.073491f,0.97002f), new Quaternion(-0.109802f,-0.443917f,-0.202858f,0.865869f)),
            new Pose(28, new Quaternion(0.279563f,-0.457154f,0.492297f,0.685929f), new Quaternion(0.22236f,0.078076f,-0.071083f,0.96923f), new Quaternion(-0.125301f,-0.372823f,-0.194439f,0.898608f)),
            new Pose(29, new Quaternion(0.309611f,-0.526976f,0.436418f,0.660286f), new Quaternion(0.224346f,0.106418f,-0.064543f,0.966529f), new Quaternion(-0.144803f,-0.278758f,-0.179829f,0.932195f)),
            new Pose(30, new Quaternion(0.339421f,-0.606686f,0.375337f,0.613064f), new Quaternion(0.227441f,0.157315f,-0.052605f,0.95956f), new Quaternion(-0.165765f,-0.165945f,-0.158048f,0.959169f)),
            new Pose(31, new Quaternion(-0.353135f,0.67602f,-0.309918f,-0.567665f), new Quaternion(0.229583f,0.200443f,-0.042291f,0.951486f), new Quaternion(-0.182951f,-0.063082f,-0.121451f,0.97355f)),
            new Pose(32, new Quaternion(-0.355139f,0.725701f,-0.25131f,-0.532989f), new Quaternion(0.231577f,0.222903f,-0.037f,0.946212f), new Quaternion(-0.190865f,0.002869f,-0.061632f,0.979675f)),
            // Bend the elbow before the crouch bottoms out so the blade clears the skirt.
            new Pose(33, new Quaternion(-0.36608125f,0.74945563f,-0.22754962f,-0.50251562f), new Quaternion(0.21869783f,0.22466543f,-0.03469196f,0.94894319f), new Quaternion(-0.19862870f,0.02779024f,-0.01805110f,0.97951442f)),
            new Pose(35, new Quaternion(-0.35734274f,0.74171394f,-0.17254124f,-0.54073665f), new Quaternion(0.22033569f,0.19188624f,-0.04273762f,0.95540847f), new Quaternion(-0.23403077f,-0.03182933f,0.04168074f,0.97081368f)),
            new Pose(36, new Quaternion(-0.34775487f,0.70215536f,-0.17643294f,-0.59574812f), new Quaternion(0.21897553f,0.16361829f,-0.04921783f,0.96065414f), new Quaternion(-0.23646951f,-0.10543488f,0.03062762f,0.96541577f)),
            new Pose(37, new Quaternion(-0.32913775f,0.64155301f,-0.20682181f,-0.66128875f), new Quaternion(0.23115968f,0.12947380f,-0.06051875f,0.96236127f), new Quaternion(-0.23894229f,-0.19621257f,0.01061462f,0.95094403f)),
            new Pose(38, new Quaternion(0.28713154f,-0.56824864f,0.24849040f,0.73000101f), new Quaternion(0.26620823f,0.08996603f,-0.08117852f,0.95626844f), new Quaternion(-0.23961226f,-0.29622994f,-0.00562955f,0.92455508f)),
            new Pose(39, new Quaternion(0.22671551f,-0.49015402f,0.29710542f,0.78744999f), new Quaternion(0.32685387f,0.04505393f,-0.11625885f,0.93681405f), new Quaternion(-0.23898012f,-0.39711467f,-0.02024359f,0.88587733f)),
            new Pose(40, new Quaternion(0.19843803f,-0.45448524f,0.32203036f,0.80645022f), new Quaternion(0.36520605f,0.02554851f,-0.13831397f,0.92023968f), new Quaternion(-0.23782406f,-0.45495265f,-0.03018888f,0.85764004f)),
            new Pose(42, new Quaternion(0.16750712f,-0.40428886f,0.33480531f,0.83450421f), new Quaternion(0.40172485f,0.01153036f,-0.15906105f,0.90176703f), new Quaternion(-0.23624445f,-0.54104754f,-0.03770961f,0.80624692f)),
        };
        // The rear step turns the chest before the feet separate. Lead
        // that turn with the arm so local roll never has to catch up in
        // a single tick. Age 8 rejoins the normal constrained ready pose.
        static readonly Pose[] rearStep =
        {
            new Pose(0, new Quaternion(-0.14916816f,0.85996776f,0.48735949f,0.02617306f), new Quaternion(0.42893672f,0.23381199f,-0.05497916f,0.87081717f), new Quaternion(-0.09537657f,0.52621382f,0.18673568f,0.82409472f)),
            new Pose(1, new Quaternion(-0.14834240f,0.88764444f,0.43597440f,0.00286292f), new Quaternion(0.44012658f,0.19007989f,-0.07812114f,0.87410258f), new Quaternion(-0.06721156f,0.53225190f,0.15161859f,0.83018210f)),
            new Pose(2, new Quaternion(-0.21332544f,0.87060698f,0.44022586f,-0.05231575f), new Quaternion(0.44439881f,0.17874235f,-0.08454653f,0.87373495f), new Quaternion(-0.09124422f,0.52726515f,0.16378372f,0.82875862f)),
            new Pose(3, new Quaternion(-0.26530194f,0.80008799f,0.51755353f,-0.14701167f), new Quaternion(0.42773383f,0.19431660f,-0.07446931f,0.87962444f), new Quaternion(-0.13801550f,0.51635219f,0.18869940f,0.82384748f)),
            new Pose(4, new Quaternion(-0.30422766f,0.78286468f,0.52664215f,-0.13121156f), new Quaternion(0.40255006f,0.22877830f,-0.05538107f,0.88461680f), new Quaternion(-0.18177980f,0.54421960f,0.15964799f,0.80330172f)),
            new Pose(5, new Quaternion(-0.26658604f,0.79625968f,0.50836942f,-0.19095269f), new Quaternion(0.42150134f,0.23513547f,-0.05383105f,0.87415682f), new Quaternion(-0.12643325f,0.51900734f,0.19599492f,0.82233327f)),
            new Pose(6, new Quaternion(-0.26126723f,0.81664399f,0.46821329f,-0.21356110f), new Quaternion(0.42639310f,0.23138834f,-0.05600509f,0.87264643f), new Quaternion(-0.11811075f,0.52090679f,0.19842657f,0.82178639f)),
            new Pose(7, new Quaternion(-0.26659506f,0.82682284f,0.43573449f,-0.23542836f), new Quaternion(0.42723333f,0.22911883f,-0.05718612f,0.87275769f), new Quaternion(-0.11271548f,0.52216102f,0.19772782f,0.82191654f)),
            new Pose(8, new Quaternion(-0.28731936f,0.82965899f,0.40872758f,-0.24910904f), new Quaternion(0.42949400f,0.23329300f,-0.05527400f,0.87066300f), new Quaternion(-0.10343301f,0.52435706f,0.19208602f,0.82307609f)),
        };
        static readonly Pose[] kickD =
        {
            new Pose(0, new Quaternion(0.081717f,-0.436938f,0.061902f,0.89363f), new Quaternion(0.316104f,-0.016661f,-0.136404f,0.93872f), new Quaternion(-0.140032f,-0.429459f,-0.045236f,0.891016f)),
            new Pose(1, new Quaternion(0.17704f,-0.197293f,0.3488f,0.898928f), new Quaternion(0.300721f,-0.142178f,-0.181143f,0.925494f), new Quaternion(-0.191834f,-0.53586f,-0.055027f,0.820382f)),
            new Pose(2, new Quaternion(0.367413f,0.012217f,0.424905f,0.827233f), new Quaternion(0.222314f,-0.232843f,-0.163603f,0.932521f), new Quaternion(-0.221941f,-0.579865f,-0.020117f,0.783642f)),
            new Pose(3, new Quaternion(0.308396f,0.027525f,0.415467f,0.85529f), new Quaternion(0.23135f,-0.241009f,-0.173788f,0.926385f), new Quaternion(-0.220346f,-0.580051f,-0.022305f,0.783894f)),
            new Pose(4, new Quaternion(0.224795f,0.043758f,0.408903f,0.883374f), new Quaternion(0.258219f,-0.243294f,-0.196257f,0.914119f), new Quaternion(-0.22452f,-0.579553f,-0.016574f,0.783221f)),
            new Pose(5, new Quaternion(0.131294f,0.065375f,0.412731f,0.898967f), new Quaternion(0.299732f,-0.239725f,-0.228611f,0.894667f), new Quaternion(-0.230994f,-0.578718f,-0.007673f,0.782092f)),
            new Pose(6, new Quaternion(0.032031f,0.092443f,0.426332f,0.89926f), new Quaternion(0.345424f,-0.23312f,-0.26346f,0.870015f), new Quaternion(-0.234824f,-0.578188f,-0.002401f,0.781377f)),
            new Pose(7, new Quaternion(-0.051512f,0.118853f,0.44623f,0.885494f), new Quaternion(0.377579f,-0.227775f,-0.287986f,0.850068f), new Quaternion(-0.236435f,-0.577958f,-0.000182f,0.781065f)),
            new Pose(9, new Quaternion(-0.15734f,0.140909f,0.476137f,0.853629f), new Quaternion(0.404794f,-0.222768f,-0.308744f,0.83138f), new Quaternion(-0.234712f,-0.578203f,0.003124f,0.781397f)),
            new Pose(10, new Quaternion(-0.182653f,0.137287f,0.481281f,0.846261f), new Quaternion(0.4103f,-0.221698f,-0.312943f,0.827388f), new Quaternion(-0.236066f,-0.578006f,0.004229f,0.78113f)),
            new Pose(11, new Quaternion(-0.198283f,0.131365f,0.485538f,0.841237f), new Quaternion(0.413581f,-0.221051f,-0.315446f,0.824973f), new Quaternion(-0.235974f,-0.578017f,0.005037f,0.781145f)),
            new Pose(12, new Quaternion(-0.19725f,0.138503f,0.492103f,0.836507f), new Quaternion(0.419869f,-0.219791f,-0.320241f,0.820273f), new Quaternion(-0.237855f,-0.577746f,0.004287f,0.780779f)),
            new Pose(13, new Quaternion(-0.188686f,0.147476f,0.500093f,0.8322f), new Quaternion(0.422389f,-0.219279f,-0.322164f,0.818361f), new Quaternion(-0.239205f,-0.57755f,0.003636f,0.780515f)),
            new Pose(14, new Quaternion(-0.175745f,0.157386f,0.501572f,0.832327f), new Quaternion(0.423286f,-0.219096f,-0.322847f,0.817677f), new Quaternion(-0.239382f,-0.577524f,0.003884f,0.780479f)),
            new Pose(15, new Quaternion(-0.155266f,0.167472f,0.497478f,0.836876f), new Quaternion(0.419284f,-0.21991f,-0.319795f,0.820714f), new Quaternion(-0.238763f,-0.577614f,0.004251f,0.7806f)),
            new Pose(16, new Quaternion(-0.130348f,0.176432f,0.48365f,0.847327f), new Quaternion(0.413747f,-0.221018f,-0.315572f,0.824851f), new Quaternion(-0.237889f,-0.577741f,0.004528f,0.780772f)),
            new Pose(18, new Quaternion(-0.080014f,0.155901f,0.462932f,0.868899f), new Quaternion(0.398102f,-0.224042f,-0.303639f,0.836136f), new Quaternion(-0.232982f,-0.578443f,0.006048f,0.78172f)),
            // Pin the old interpolated pose at the last live sample.
            new Pose(20, new Quaternion(-0.06792857f,0.14339610f,0.45373274f,0.87689787f), new Quaternion(0.43526723f,-0.21372425f,-0.32906988f,0.81029464f), new Quaternion(-0.18728452f,-0.57908523f,-0.00373989f,0.79345498f)),
            // The sweep is live through age 20. As the planted hip turns
            // back, open the elbow over the whole rise. Carry the hilt
            // outboard while the edge passes the head, then lower the hand.
            new Pose(21, new Quaternion(-0.12592765f,0.17387735f,0.45347905f,0.86502350f), new Quaternion(0.48182185f,-0.20412984f,-0.36539640f,0.76984685f), new Quaternion(-0.12858264f,-0.52469557f,-0.01361202f,0.84141296f)),
            new Pose(22, new Quaternion(-0.22187282f,0.24059982f,0.43573968f,0.83845996f), new Quaternion(0.52451012f,-0.19294615f,-0.39786488f,0.72757436f), new Quaternion(-0.03978178f,-0.41894511f,-0.01851854f,0.90695064f)),
            new Pose(23, new Quaternion(-0.31654924f,0.32933651f,0.39678622f,0.79617507f), new Quaternion(0.56157474f,-0.17001145f,-0.40791170f,0.69952696f), new Quaternion(0.05510485f,-0.30138348f,-0.00117741f,0.95190864f)),
            new Pose(24, new Quaternion(-0.39765696f,0.43059757f,0.31361745f,0.74706009f), new Quaternion(0.60544021f,-0.11851386f,-0.37963612f,0.68940049f), new Quaternion(0.15422002f,-0.18012893f,0.02100828f,0.97125095f)),
            new Pose(25, new Quaternion(-0.45056566f,0.54862563f,0.18902149f,0.67843303f), new Quaternion(0.64938047f,-0.03855444f,-0.30996192f,0.69335573f), new Quaternion(0.23237953f,-0.04165345f,0.02818545f,0.97132401f)),
            new Pose(26, new Quaternion(-0.45691260f,0.68032320f,0.08501476f,0.56671308f), new Quaternion(0.69074203f,0.07046287f,-0.20463582f,0.68995262f), new Quaternion(0.23546327f,0.11209170f,-0.01261697f,0.96531514f)),
            new Pose(27, new Quaternion(-0.46525894f,0.78832485f,0.09459962f,0.39131696f), new Quaternion(0.70192461f,0.18104084f,-0.09216891f,0.68266459f), new Quaternion(0.22771177f,0.26446015f,-0.05454929f,0.93553864f)),
            new Pose(28, new Quaternion(-0.39685820f,0.87385752f,0.13553718f,0.24598022f), new Quaternion(0.70531738f,0.18016481f,-0.09260673f,0.67933205f), new Quaternion(0.16936399f,0.39466468f,-0.01407166f,0.90297155f)),
            new Pose(29, new Quaternion(-0.30054879f,0.92582644f,0.19614548f,0.11850224f), new Quaternion(0.70031410f,0.17720813f,-0.09623269f,0.68476033f), new Quaternion(0.10729371f,0.46785114f,0.04579001f,0.87607457f)),
            new Pose(30, new Quaternion(-0.21301822f,0.94192350f,0.25929970f,0.01292359f), new Quaternion(0.66775758f,0.18146249f,-0.09509324f,0.71563150f), new Quaternion(0.04979979f,0.50395416f,0.10269453f,0.85615654f)),
            new Pose(31, new Quaternion(-0.15893377f,0.93596349f,0.30789568f,-0.06255117f), new Quaternion(0.60765748f,0.18930160f,-0.09029541f,0.76600524f), new Quaternion(0.00053931f,0.51470475f,0.14396234f,0.84519440f)),
            new Pose(32, new Quaternion(-0.13992557f,0.92415418f,0.33890893f,-0.10724097f), new Quaternion(0.52892384f,0.19769276f,-0.08186848f,0.82125191f), new Quaternion(-0.03826782f,0.51330888f,0.16415857f,0.84148769f)),
            new Pose(33, new Quaternion(-0.14397005f,0.91594257f,0.35346072f,-0.12404577f), new Quaternion(0.45128140f,0.20582493f,-0.07111232f,0.86540409f), new Quaternion(-0.06832100f,0.51020787f,0.16999420f,0.84031074f)),
            new Pose(34, new Quaternion(-0.15717949f,0.91325436f,0.35613387f,-0.12012393f), new Quaternion(0.38709502f,0.21507734f,-0.06002922f,0.89459247f), new Quaternion(-0.09053456f,0.51018723f,0.16998488f,0.83822290f)),
            new Pose(35, new Quaternion(-0.17137617f,0.91328791f,0.35440373f,-0.10456287f), new Quaternion(0.33648589f,0.22544491f,-0.05006015f,0.91293254f), new Quaternion(-0.10621299f,0.51334158f,0.16761389f,0.83492803f)),
            new Pose(36, new Quaternion(-0.18307276f,0.91420229f,0.35158931f,-0.08428219f), new Quaternion(0.29811218f,0.23546779f,-0.04209782f,0.92407349f), new Quaternion(-0.11663552f,0.51799079f,0.16432764f,0.83131109f)),
            new Pose(37, new Quaternion(-0.19156747f,0.91567017f,0.34773274f,-0.06270552f), new Quaternion(0.27113130f,0.24408235f,-0.03632304f,0.93037211f), new Quaternion(-0.12272990f,0.52288297f,0.16082889f,0.82804881f)),
            new Pose(38, new Quaternion(-0.19809149f,0.91688382f,0.34393368f,-0.04234915f), new Quaternion(0.25138266f,0.24968945f,-0.03252357f,0.93456094f), new Quaternion(-0.12622513f,0.52630542f,0.15675365f,0.82613444f)),
            new Pose(39, new Quaternion(-0.204501f,0.9172f,0.341078f,-0.024295f), new Quaternion(0.23396f,0.250498f,-0.030367f,0.938931f), new Quaternion(-0.129457f,0.526505f,0.151715f,0.826448f)),
            new Pose(42, new Quaternion(-0.207267f,0.914249f,0.347585f,0.019343f), new Quaternion(0.23119f,0.240719f,-0.032493f,0.942099f), new Quaternion(-0.13277f,0.526689f,0.146557f,0.826736f)),
            new Pose(45, new Quaternion(-0.21131f,0.911904f,0.349752f,0.038126f), new Quaternion(0.230379f,0.219333f,-0.037715f,0.94731f), new Quaternion(-0.131445f,0.519214f,0.149749f,0.831092f)),
        };
        // Keep the guard on the outside of the support leg. Dip under the
        // free sleeve as the hips pass, then let the elbow open through the
        // heel strike. Unwind the hilt above the belt as the foot lands.
        static readonly Pose[] kickB =
        {
            new Pose(0, new Quaternion(-0.14833472f,0.84743513f,0.50680004f,0.05481083f), new Quaternion(0.40494996f,0.23037916f,-0.05482626f,0.88313932f), new Quaternion(-0.09078927f,0.60592457f,0.12152149f,0.78092589f)),
            new Pose(1, new Quaternion(-0.10163868f,0.79936808f,0.57043003f,0.15902775f), new Quaternion(0.37541034f,0.26117785f,-0.03909382f,0.88843957f), new Quaternion(-0.08914644f,0.69042429f,0.06582642f,0.71486648f)),
            new Pose(2, new Quaternion(-0.04481246f,0.78645742f,0.58410409f,0.19570126f), new Quaternion(0.45238330f,0.24753910f,-0.04904819f,0.85537595f), new Quaternion(-0.14414789f,0.73991469f,0.00602122f,0.65704747f)),
            new Pose(3, new Quaternion(-0.02096372f,0.78763538f,0.57807135f,0.21218990f), new Quaternion(0.51669727f,0.22479007f,-0.06404623f,0.82364521f), new Quaternion(-0.16162284f,0.78641823f,-0.02669782f,0.59557674f)),
            new Pose(4, new Quaternion(-0.06352489f,0.79275684f,0.55703685f,0.23918847f), new Quaternion(0.44347448f,0.24701441f,-0.04904746f,0.86017941f), new Quaternion(-0.15974934f,0.82684867f,0.01181833f,0.53913056f)),
            new Pose(5, new Quaternion(-0.05735633f,0.81592580f,0.57005749f,0.07752291f), new Quaternion(0.33284276f,0.22118185f,-0.05121489f,0.91524386f), new Quaternion(-0.14187632f,0.77737875f,0.07191200f,0.60859022f)),
            new Pose(6, new Quaternion(-0.04056221f,0.80063039f,0.58993124f,-0.09657544f), new Quaternion(0.28308663f,0.18593246f,-0.05572398f,0.93924753f), new Quaternion(-0.10452935f,0.71925686f,0.10884704f,0.67815596f)),
            new Pose(7, new Quaternion(-0.03389754f,0.75758098f,0.59586445f,-0.26432475f), new Quaternion(0.28443894f,0.14651759f,-0.06839159f,0.94496015f), new Quaternion(-0.07580538f,0.64930500f,0.13977024f,0.74372095f)),
            new Pose(8, new Quaternion(-0.06057800f,0.71364981f,0.58956881f,-0.37342051f), new Quaternion(0.30537090f,0.12587644f,-0.08016924f,0.94046618f), new Quaternion(-0.07333831f,0.58556756f,0.18045910f,0.78687142f)),
            new Pose(9, new Quaternion(-0.09572263f,0.68509615f,0.57649132f,-0.43490022f), new Quaternion(0.32703748f,0.12130705f,-0.08717957f,0.93312958f), new Quaternion(-0.09370486f,0.53569830f,0.20741298f,0.81315840f)),
            new Pose(10, new Quaternion(-0.11790259f,0.66634000f,0.56673392f,-0.47000281f), new Quaternion(0.34206422f,0.12546595f,-0.08926163f,0.92697504f), new Quaternion(-0.11969093f,0.49828840f,0.20939667f,0.83278796f)),
            new Pose(11, new Quaternion(-0.12871391f,0.65646102f,0.56180053f,-0.48669479f), new Quaternion(0.35238007f,0.13495995f,-0.08788995f,0.92189449f), new Quaternion(-0.14430976f,0.47128290f,0.19428437f,0.84812777f)),
            new Pose(12, new Quaternion(-0.13699267f,0.65723193f,0.55966560f,-0.48585349f), new Quaternion(0.36004939f,0.15002958f,-0.08340022f,0.91700598f), new Quaternion(-0.16777415f,0.45436622f,0.17484776f,0.85722310f)),
            new Pose(13, new Quaternion(-0.13545111f,0.65102818f,0.55995829f,-0.49422871f), new Quaternion(0.36737586f,0.16159142f,-0.08003669f,0.91242387f), new Quaternion(-0.18103163f,0.43492664f,0.15905007f,0.86762287f)),
            new Pose(14, new Quaternion(-0.13459229f,0.65474933f,0.56212387f,-0.48703694f), new Quaternion(0.37381609f,0.17895197f,-0.07383584f,0.90707552f), new Quaternion(-0.19260221f,0.42549678f,0.14644297f,0.87201568f)),
            new Pose(15, new Quaternion(-0.13255081f,0.66077753f,0.56417239f,-0.47698308f), new Quaternion(0.37814961f,0.19660685f,-0.06694367f,0.90214587f), new Quaternion(-0.20041985f,0.41962727f,0.13571677f,0.87482901f)),
            new Pose(16, new Quaternion(-0.13009146f,0.66779748f,0.56575703f,-0.46587737f), new Quaternion(0.38133289f,0.21340659f,-0.06010693f,0.89745753f), new Quaternion(-0.20585768f,0.41616161f,0.12717620f,0.87650348f)),
            new Pose(17, new Quaternion(-0.12812287f,0.67473013f,0.56660121f,-0.45528765f), new Quaternion(0.38346087f,0.22821106f,-0.05390871f,0.89329241f), new Quaternion(-0.20974293f,0.41393020f,0.12071919f,0.87755146f)),
            new Pose(18, new Quaternion(-0.12639693f,0.68019337f,0.56690528f,-0.44719033f), new Quaternion(0.38504117f,0.23982989f,-0.04898022f,0.88984598f), new Quaternion(-0.21211609f,0.41160604f,0.11650599f,0.87864304f)),
            new Pose(19, new Quaternion(-0.12501516f,0.68340243f,0.56720263f,-0.44228216f), new Quaternion(0.38611884f,0.24772743f,-0.04560179f,0.88739159f), new Quaternion(-0.21301881f,0.40854375f,0.11480676f,0.88007636f)),
            new Pose(20, new Quaternion(-0.12445329f,0.68478092f,0.56772052f,-0.43963607f), new Quaternion(0.38566211f,0.25220144f,-0.04361087f,0.88642950f), new Quaternion(-0.21223639f,0.40495138f,0.11574496f,0.88180111f)),
            new Pose(21, new Quaternion(-0.12435072f,0.68561974f,0.56842799f,-0.43743811f), new Quaternion(0.38323596f,0.25416644f,-0.04260385f,0.88696929f), new Quaternion(-0.20886454f,0.40166959f,0.11984901f,0.88355722f)),
            new Pose(22, new Quaternion(-0.12440397f,0.68785321f,0.56846760f,-0.43385043f), new Quaternion(0.38074249f,0.25468939f,-0.04222492f,0.88791077f), new Quaternion(-0.20295671f,0.39957456f,0.12914448f,0.88457360f)),
            new Pose(23, new Quaternion(-0.13417719f,0.70969038f,0.56579496f,-0.39775886f), new Quaternion(0.35838877f,0.25724695f,-0.03971628f,0.89655123f), new Quaternion(-0.20364890f,0.44416271f,0.13136945f,0.86254779f)),
            new Pose(24, new Quaternion(-0.14675479f,0.73300418f,0.56289105f,-0.35259263f), new Quaternion(0.32679292f,0.26053405f,-0.03613968f,0.90775675f), new Quaternion(-0.20197207f,0.48878862f,0.13503691f,0.83788901f)),
            new Pose(25, new Quaternion(-0.15966408f,0.74642920f,0.56329445f,-0.31630712f), new Quaternion(0.29612574f,0.26029648f,-0.03359287f,0.91838271f), new Quaternion(-0.19347758f,0.50791464f,0.14583202f,0.82663303f)),
            new Pose(26, new Quaternion(-0.17010393f,0.74905272f,0.56924753f,-0.29315854f), new Quaternion(0.26598125f,0.24892950f,-0.03394386f,0.93066422f), new Quaternion(-0.16613963f,0.50252562f,0.16125839f,0.83298341f)),
            new Pose(27, new Quaternion(-0.17862696f,0.74455221f,0.58004183f,-0.27800342f), new Quaternion(0.23505445f,0.22954294f,-0.03516323f,0.94383420f), new Quaternion(-0.11513435f,0.48139530f,0.17630519f,0.85083437f)),
            new Pose(28, new Quaternion(-0.18459294f,0.73993880f,0.59187136f,-0.26096802f), new Quaternion(0.21099538f,0.21427574f,-0.03501997f,0.95306897f), new Quaternion(-0.05566799f,0.46011861f,0.19166336f,0.86513415f)),
            new Pose(29, new Quaternion(-0.17771626f,0.75008160f,0.59362307f,-0.23109776f), new Quaternion(0.21285542f,0.22005263f,-0.03377915f,0.95138235f), new Quaternion(-0.02214908f,0.46143838f,0.21196079f,0.86119490f)),
            new Pose(30, new Quaternion(-0.16543813f,0.76286718f,0.59530075f,-0.19047547f), new Quaternion(0.21395327f,0.23487851f,-0.03039132f,0.94769850f), new Quaternion(0.00515100f,0.47285469f,0.23131926f,0.85021957f)),
            new Pose(31, new Quaternion(-0.15267330f,0.77180797f,0.59933174f,-0.14766445f), new Quaternion(0.21428461f,0.24961895f,-0.02699000f,0.94395128f), new Quaternion(0.02700531f,0.48749902f,0.24103475f,0.83875960f)),
            new Pose(32, new Quaternion(-0.14220744f,0.77759204f,0.60249948f,-0.11010014f), new Quaternion(0.21454934f,0.26011873f,-0.02464833f,0.94111598f), new Quaternion(0.04120475f,0.50221227f,0.23890189f,0.83006680f)),
            new Pose(33, new Quaternion(-0.13538145f,0.78176290f,0.60302389f,-0.08295069f), new Quaternion(0.21459129f,0.26470168f,-0.02373564f,0.93985117f), new Quaternion(0.05198187f,0.51290540f,0.23343410f,0.82446010f)),
            new Pose(34, new Quaternion(-0.13071599f,0.78618883f,0.60048243f,-0.06512525f), new Quaternion(0.21455520f,0.26531802f,-0.02380026f,0.93968397f), new Quaternion(0.05115966f,0.52323185f,0.21262981f,0.82365022f)),
            new Pose(35, new Quaternion(-0.12766839f,0.79081037f,0.59605206f,-0.05515155f), new Quaternion(0.21408369f,0.26383861f,-0.02434163f,0.94019405f), new Quaternion(0.03840576f,0.53347995f,0.17825399f,0.82592352f)),
            new Pose(36, new Quaternion(-0.12679854f,0.79498258f,0.59109672f,-0.05029415f), new Quaternion(0.21392890f,0.26158949f,-0.02509148f,0.94083781f), new Quaternion(0.02184351f,0.54140837f,0.14396979f,0.82805347f)),
            new Pose(37, new Quaternion(-0.12878303f,0.79914911f,0.58521970f,-0.04789093f), new Quaternion(0.21386176f,0.25921442f,-0.02584113f,0.94148992f), new Quaternion(0.00616228f,0.54642769f,0.11684008f,0.82929319f)),
            new Pose(38, new Quaternion(-0.13302650f,0.80340801f,0.57845825f,-0.04717602f), new Quaternion(0.21378997f,0.25674505f,-0.02654181f,0.94216313f), new Quaternion(-0.00776672f,0.54899749f,0.09636682f,0.83021375f)),
            new Pose(39, new Quaternion(-0.13849864f,0.80732741f,0.57160249f,-0.04807476f), new Quaternion(0.21379572f,0.25418649f,-0.02718032f,0.94283713f), new Quaternion(-0.01980883f,0.54979668f,0.08086909f,0.83113862f)),
            new Pose(40, new Quaternion(-0.14488867f,0.81091524f,0.56475366f,-0.04976988f), new Quaternion(0.21378220f,0.25168921f,-0.02775321f,0.94349323f), new Quaternion(-0.03078585f,0.54962447f,0.06898281f,0.83198951f)),
            new Pose(41, new Quaternion(-0.15214882f,0.81441917f,0.55764072f,-0.05107823f), new Quaternion(0.21387761f,0.24958118f,-0.02824918f,0.94401673f), new Quaternion(-0.04219611f,0.54938825f,0.05837258f,0.83245701f)),
        };
        internal const float BraceSeconds = 3f / 60f;
        internal const float ChestSeconds = 4f / 60f;
        internal const float LowerSeconds = 10f / 60f;

        static Pose Stance(float brace, float rest, float elbowFollow)
        {
            // Ease to zero speed at either end without bunching the three
            // frames of a fast catch into one. Reversing retraces the same arc.
            float x = 2f * brace - 1f;
            float t = brace + brace * (1f - brace) * x * x * x;
            float bend = t * (1f - t);
            Pose low = ready[0].Blend(relaxed, rest);
            // Fold the elbow first. The wrist finishes last and never drives
            // the sword independently of the fingers.
            Quaternion upper = Quaternion.Slerp(low.arm, guard.arm, t - .12f * bend);
            Quaternion fore = Quaternion.Slerp(low.elbow, guard.elbow, t + .32f * bend);
            Quaternion hand = Quaternion.Slerp(low.wrist, guard.wrist, t - .19f * bend);
            Vector3 hinge = new Vector3(.925f, 0f, -.38f);
            return new Pose(0, upper, Quaternion.AngleAxis(elbowFollow, hinge) * fore, hand);
        }

        // A straight interpolation across the low pivot picks opposite
        // winding directions for the humerus and wrist. Pass through the
        // entry grip first, then follow the authored turn down to the floor.
        internal static Pose PivotGrip(MoveId move, Pose from, int age, int joinAge)
        {
            if (move == MoveId.KickBack)
            {
                // The first three keys already lead from relaxed. Only
                // carry over an offset when the kick follows a higher grip.
                float weight = Mathf.Clamp01(Quaternion.Angle(from.arm, relaxed.arm) / 58f);
                float fade = Mathf.SmoothStep(1f, 0f, (age + 1f) / (joinAge + 1f));
                return kickB[age].Blend(from, weight * fade);
            }
            if (age <= 2) return from.Blend(kickD[0], (age + 1f) / 3f);
            // Slow the flip to half speed, then catch up over the settled
            // part of the track. The original pose is reached at age 12.
            float clock = age <= 6 ? .5f * (age - 2) : age <= 8 ? age - 4 : 2 * age - joinAge;
            int tick = Mathf.FloorToInt(clock);
            Pose a = Sample(move, tick, 0f, 0f, 0f);
            return clock == tick ? a : a.Blend(Sample(move, tick + 1, 0f, 0f, 0f), clock - tick);
        }

        // The stepping opener leaves the chest closer to square. When a
        // short recoil goes straight into a kick, let the forearm roll out
        // across three ticks. Keep the actual upper arm and hand keys.
        internal static Pose RecoilPivot(int age)
        {
            Pose p = Sample(MoveId.Kick, age, 0f, 0f, 0f);
            Quaternion elbow = age switch
            {
                4 => new Quaternion(0.25249262f,0.09466524f,-0.07575891f,0.95997216f),
                5 => new Quaternion(0.30162883f,0.06888569f,-0.10294004f,0.94534552f),
                6 => new Quaternion(0.32392343f,-0.04014201f,-0.15210709f,0.93291246f),
                _ => p.elbow
            };
            return new Pose(age, p.arm, elbow, p.wrist);
        }

        internal static Pose Sample(MoveId move, int age, float brace, float rest, float elbowFollow, bool stepCut = false)
        {
            if (move == MoveId.None) return Stance(brace, rest, elbowFollow);
            if (move == MoveId.DashBack && (uint)age < rearStep.Length) return rearStep[age];
            Pose[] arc = move switch
            {
                MoveId.Jab => stepCut ? stepJab : jab,
                MoveId.Heavy => heavy,
                MoveId.WeaponUp => up,
                MoveId.WeaponDown => down,
                MoveId.WeaponForward => forward,
                MoveId.WeaponBack => back,
                MoveId.Cross => cross,
                MoveId.Finisher => finish,
                MoveId.Kick => kick,
                MoveId.KickForward => kickF,
                MoveId.KickUp => kickU,
                MoveId.KickDown => kickD,
                MoveId.KickBack => kickB,
                _ => ready
            };
            if (arc.Length==1) return arc[0];
            int last=arc.Length-1;
            if (age>=arc[last].age) return arc[last].Blend(ready[0],(age-arc[last].age)/8f);
            int i=0;
            while (i+1<last && age>arc[i+1].age) ++i;
            Pose a=arc[i], b=arc[i+1];
            return a.Blend(b,(age-a.age)/(float)(b.age-a.age));
        }
    }
}
