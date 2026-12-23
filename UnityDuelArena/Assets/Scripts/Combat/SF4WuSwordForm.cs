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
        // Fold briefly, strike the diagonal, let the point run on below the wrist.
        static readonly Pose[] stepJab =
        {
            new Pose(0, new Quaternion(-0.30907443f,0.86294013f,0.34879546f,0.19531783f), new Quaternion(0.31658897f,0.24534298f,-0.04067633f,0.91538171f), new Quaternion(-0.18960492f,0.67684261f,0.13666718f,0.69803734f)),
            new Pose(1, new Quaternion(-0.33637426f,0.89103078f,0.29724395f,0.06754660f), new Quaternion(0.37261634f,0.23990561f,-0.04788879f,0.89515866f), new Quaternion(-0.21320883f,0.57567139f,0.09557895f,0.78358734f)),
            new Pose(2, new Quaternion(-0.34221179f,0.89653482f,0.28113972f,0.00876731f), new Quaternion(0.44983384f,0.23070355f,-0.05787326f,0.86085775f), new Quaternion(-0.22383168f,0.51561207f,0.06691383f,0.82435800f)),
            new Pose(3, new Quaternion(-0.35830526f,0.88880938f,0.28484976f,-0.02226737f), new Quaternion(0.54237068f,0.22294877f,-0.06559741f,0.80735672f), new Quaternion(-0.22970310f,0.48171024f,0.05686471f,0.84377612f)),
            new Pose(4, new Quaternion(-0.38298141f,0.87895529f,0.28336581f,-0.02160235f), new Quaternion(0.60074054f,0.21433797f,-0.07077004f,0.76691697f), new Quaternion(-0.23490814f,0.47352922f,0.05322195f,0.84720462f)),
            new Pose(5, new Quaternion(-0.41486106f,0.86680396f,0.27639214f,0.01218944f), new Quaternion(0.61123832f,0.20972130f,-0.07394695f,0.75956339f), new Quaternion(-0.23216247f,0.49454021f,0.05484226f,0.83577682f)),
            new Pose(6, new Quaternion(-0.45284630f,0.84664792f,0.26838832f,0.07800795f), new Quaternion(0.57777364f,0.20935491f,-0.07510202f,0.78530747f), new Quaternion(-0.21814786f,0.54995310f,0.06950096f,0.80320154f)),
            new Pose(7, new Quaternion(-0.47855775f,0.81955695f,0.25983433f,0.17831157f), new Quaternion(0.50458454f,0.21525088f,-0.06955203f,0.83320107f), new Quaternion(-0.19402477f,0.62733685f,0.09559581f,0.74810715f)),
            new Pose(8, new Quaternion(-0.48643188f,0.77641698f,0.25546504f,0.30870424f), new Quaternion(0.41637649f,0.22702797f,-0.05736183f,0.87852066f), new Quaternion(-0.16904236f,0.71667259f,0.13775763f,0.66244087f)),
            new Pose(9, new Quaternion(-0.48615423f,0.70520117f,0.27295024f,0.43799946f), new Quaternion(0.37785962f,0.23939006f,-0.04858972f,0.89305854f), new Quaternion(-0.14282484f,0.80341824f,0.18518850f,0.54756316f)),
            new Pose(10, new Quaternion(-0.48036414f,0.61269865f,0.33106858f,0.53314562f), new Quaternion(0.41105159f,0.23567491f,-0.05283938f,0.87903466f), new Quaternion(-0.11687060f,0.87419139f,0.20278875f,0.42544963f)),
            new Pose(11, new Quaternion(-0.47350314f,0.55010022f,0.36873807f,0.58070368f), new Quaternion(0.46924133f,0.23266640f,-0.05781049f,0.84990404f), new Quaternion(-0.09866580f,0.90333723f,0.21236383f,0.35937238f)),
            new Pose(12, new Quaternion(-0.45947484f,0.49765234f,0.36325067f,0.63974524f), new Quaternion(0.49815842f,0.24160089f,-0.05343951f,0.83103033f), new Quaternion(-0.09104064f,0.90791221f,0.21579046f,0.34762264f)),
            new Pose(13, new Quaternion(-0.43710896f,0.44625274f,0.37968435f,0.68237383f), new Quaternion(0.50683622f,0.24890707f,-0.04900698f,0.82386930f), new Quaternion(-0.09348228f,0.90620882f,0.21471321f,0.35205807f)),
            new Pose(14, new Quaternion(-0.41730144f,0.41815793f,0.40162226f,0.69978783f), new Quaternion(0.51352981f,0.23759651f,-0.05599678f,0.82261740f), new Quaternion(-0.09946596f,0.90174839f,0.21194420f,0.36336761f)),
            new Pose(15, new Quaternion(-0.40703145f,0.41478940f,0.43025066f,0.69076734f), new Quaternion(0.54267392f,0.22142851f,-0.06661885f,0.80748768f), new Quaternion(-0.10912129f,0.89009887f,0.20711294f,0.39105087f)),
            new Pose(16, new Quaternion(-0.39789296f,0.41114575f,0.47050387f,0.67176370f), new Quaternion(0.55162381f,0.21522319f,-0.07090358f,0.80272214f), new Quaternion(-0.12041881f,0.87288051f,0.20070327f,0.42813214f)),
            new Pose(17, new Quaternion(-0.37064406f,0.42520912f,0.49231159f,0.66290986f), new Quaternion(0.53088746f,0.21697866f,-0.06939335f,0.81624955f), new Quaternion(-0.13483832f,0.86390779f,0.19636542f,0.44375960f)),
            new Pose(18, new Quaternion(-0.33953615f,0.45517820f,0.50146189f,0.65273576f), new Quaternion(0.50544519f,0.22347127f,-0.06456943f,0.83091308f), new Quaternion(-0.14477999f,0.86037825f,0.19415087f,0.44843446f)),
            new Pose(19, new Quaternion(-0.31210493f,0.49946124f,0.50316707f,0.63241749f), new Quaternion(0.48767875f,0.23124510f,-0.05927975f,0.83975059f), new Quaternion(-0.14825673f,0.85720252f,0.19210450f,0.45422422f)),
            new Pose(20, new Quaternion(-0.28747623f,0.55626527f,0.49614101f,0.60147358f), new Quaternion(0.46892509f,0.23725891f,-0.05519276f,0.84898247f), new Quaternion(-0.15064423f,0.85036539f,0.19031009f,0.46686946f)),
            new Pose(21, new Quaternion(-0.26388247f,0.61910367f,0.47884391f,0.56372440f), new Quaternion(0.44150337f,0.24115332f,-0.05185986f,0.86268790f), new Quaternion(-0.15380986f,0.83928388f,0.18777434f,0.48650374f)),
            new Pose(22, new Quaternion(-0.24814674f,0.67576774f,0.45627153f,0.52304632f), new Quaternion(0.41332681f,0.24481881f,-0.04846156f,0.87571467f), new Quaternion(-0.15799393f,0.82708100f,0.18427254f,0.50696999f)),
            new Pose(23, new Quaternion(-0.24284306f,0.71808942f,0.43435552f,0.48652864f), new Quaternion(0.38958278f,0.24763720f,-0.04577662f,0.88589253f), new Quaternion(-0.16288014f,0.81841547f,0.17993932f,0.52085317f)),
            new Pose(24, new Quaternion(-0.24699473f,0.74926645f,0.41715459f,0.45119336f), new Quaternion(0.37532654f,0.24921456f,-0.04421031f,0.89166560f), new Quaternion(-0.16989141f,0.80995804f,0.17324638f,0.53393874f)),
            new Pose(25, new Quaternion(-0.25599696f,0.77332186f,0.40767489f,0.41260156f), new Quaternion(0.37615129f,0.24909886f,-0.04431753f,0.89134501f), new Quaternion(-0.17318929f,0.79829967f,0.16311759f,0.55327729f)),
            new Pose(26, new Quaternion(-0.26298982f,0.79124450f,0.40650223f,0.37352969f), new Quaternion(0.39193873f,0.24639415f,-0.04658384f,0.88515756f), new Quaternion(-0.16413636f,0.78489854f,0.15127044f,0.57802318f)),
            new Pose(27, new Quaternion(-0.26667755f,0.80483388f,0.40788557f,0.33875488f), new Quaternion(0.41065973f,0.24092441f,-0.05033512f,0.87794099f), new Quaternion(-0.14953050f,0.77074170f,0.14229795f,0.60278450f)),
            new Pose(28, new Quaternion(-0.26853317f,0.81574987f,0.40566954f,0.31284870f), new Quaternion(0.41751365f,0.23608477f,-0.05309959f,0.87585773f), new Quaternion(-0.14034233f,0.75651302f,0.13804750f,0.62364651f)),
            new Pose(29, new Quaternion(-0.27140927f,0.82532820f,0.39581374f,0.29749261f), new Quaternion(0.40399654f,0.23508959f,-0.05258642f,0.88247059f), new Quaternion(-0.14263553f,0.74296458f,0.13742962f,0.63935267f)),
            new Pose(30, new Quaternion(-0.27754995f,0.83462970f,0.37663669f,0.29069587f), new Quaternion(0.37425311f,0.23803329f,-0.04886330f,0.89492298f), new Quaternion(-0.15544752f,0.72999623f,0.13760862f,0.65115700f)),
            new Pose(31, new Quaternion(-0.28570396f,0.84371333f,0.35282171f,0.28642261f), new Quaternion(0.33892991f,0.24263577f,-0.04384615f,0.90792726f), new Quaternion(-0.17494341f,0.71636606f,0.13665245f,0.66146850f)),
            new Pose(32, new Quaternion(-0.29143180f,0.85277822f,0.33472930f,0.27530546f), new Quaternion(0.31524773f,0.24545783f,-0.04054956f,0.91581933f), new Quaternion(-0.19228114f,0.70145261f,0.13292081f,0.67329359f)),
            new Pose(34, new Quaternion(-0.29068857f,0.86993512f,0.33177539f,0.22054056f), new Quaternion(0.33410352f,0.24373989f,-0.04297978f,0.90946052f), new Quaternion(-0.20041512f,0.66987175f,0.12026134f,0.70472891f)),
            new Pose(35, new Quaternion(-0.28925702f,0.87841178f,0.32702764f,0.19436057f), new Quaternion(0.33867941f,0.24330304f,-0.04357090f,0.90785542f), new Quaternion(-0.20493396f,0.65367743f,0.11233160f,0.71978434f)),
        };
        // Only the buffered step cut runs this track. Carry the grip
        // outside the far sleeve before the chest turns, keeping the elbow
        // flexed. The first key is a reach target from the actual last grip.
        // Carry the second cut across the waist rather than lifting through the first arc again.
        static readonly Pose[] passSleeve =
        {
            new Pose(0, new Quaternion(-0.40929630f,0.56315957f,0.52187721f,0.49292191f), new Quaternion(0.48962427f,0.17885263f,-0.08823498f,0.84881941f), new Quaternion(-0.16914442f,0.76768241f,0.19254855f,0.58734907f)),
            new Pose(1, new Quaternion(-0.44081520f,0.65897001f,0.48338848f,0.37118198f), new Quaternion(0.41808455f,0.15958892f,-0.08889877f,0.88985038f), new Quaternion(-0.20167419f,0.67221792f,0.17691384f,0.69003774f)),
            new Pose(2, new Quaternion(-0.44614850f,0.74689023f,0.41190210f,0.27100399f), new Quaternion(0.31301173f,0.13278736f,-0.08271926f,0.93677569f), new Quaternion(-0.20674522f,0.55539298f,0.12814637f,0.79521919f)),
            new Pose(3, new Quaternion(-0.45952865f,0.80897407f,0.34119296f,0.13409596f), new Quaternion(0.26095113f,0.09062879f,-0.09081152f,0.95678848f), new Quaternion(-0.21614805f,0.42398271f,0.07208566f,0.87653998f)),
            new Pose(4, new Quaternion(-0.45860820f,0.84375767f,0.27836261f,-0.01630268f), new Quaternion(0.25143585f,0.04360543f,-0.10565968f,0.96110073f), new Quaternion(-0.21903567f,0.29586571f,-0.01571711f,0.92964500f)),
            new Pose(5, new Quaternion(-0.42440165f,0.85515888f,0.24097690f,-0.17469018f), new Quaternion(0.28450978f,0.01149501f,-0.12727896f,0.95011690f), new Quaternion(-0.19402955f,0.16754447f,-0.11012907f,0.96028796f)),
            new Pose(6, new Quaternion(-0.38065951f,0.83810055f,0.20752400f,-0.33108850f), new Quaternion(0.35128928f,0.00245449f,-0.15203975f,0.92383642f), new Quaternion(-0.15938032f,0.02497795f,-0.18295458f,0.96979464f)),
            new Pose(7, new Quaternion(-0.34916311f,0.79864575f,0.15253299f,-0.46581516f), new Quaternion(0.39933389f,-0.02236187f,-0.17577546f,0.89951953f), new Quaternion(-0.12104772f,-0.09320017f,-0.19902830f,0.96801287f)),
            new Pose(8, new Quaternion(-0.34114743f,0.76406552f,0.09979272f,-0.53838994f), new Quaternion(0.38075398f,-0.05142391f,-0.18260677f,0.90500650f), new Quaternion(-0.08899291f,-0.16287314f,-0.15400832f,0.97048135f)),
            new Pose(9, new Quaternion(0.33347034f,-0.74516861f,-0.06596085f,0.57373377f), new Quaternion(0.32284545f,-0.08655202f,-0.16925780f,0.92716307f), new Quaternion(-0.07317832f,-0.19820969f,-0.08827734f,0.97342949f)),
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
        // Hang the point overhead, fall into contact and circle back from the extended low hand.
        static readonly Pose[] heavy =
        {
            new Pose(0, new Quaternion(-0.17301054f,0.88315964f,0.43547432f,-0.02141326f), new Quaternion(0.41656317f,0.22929728f,-0.05587085f,0.87793868f), new Quaternion(-0.14658754f,0.51296361f,0.18546069f,0.82521801f)),
            new Pose(1, new Quaternion(-0.17852475f,0.89160093f,0.40847148f,-0.07954708f), new Quaternion(0.46954855f,0.22588884f,-0.06053470f,0.85137180f), new Quaternion(-0.15973042f,0.48638551f,0.17746725f,0.84048837f)),
            new Pose(2, new Quaternion(-0.18412052f,0.89675996f,0.37400106f,-0.14847359f), new Quaternion(0.53059370f,0.22077318f,-0.06581882f,0.81571896f), new Quaternion(-0.17516985f,0.45391705f,0.16765424f,0.85741873f)),
            new Pose(3, new Quaternion(-0.18795996f,0.89694228f,0.34338462f,-0.20555438f), new Quaternion(0.57968841f,0.21562717f,-0.06999114f,0.78266692f), new Quaternion(-0.18788068f,0.42612591f,0.15921557f,0.87049869f)),
            new Pose(4, new Quaternion(-0.18933535f,0.89589433f,0.33010756f,-0.22924764f), new Quaternion(0.59967444f,0.21324043f,-0.07166776f,0.76797319f), new Quaternion(-0.19314612f,0.41432048f,0.15562046f,0.87567996f)),
            new Pose(5, new Quaternion(-0.18151880f,0.87828704f,0.36940841f,-0.24331099f), new Quaternion(0.66362131f,0.19881282f,-0.07949402f,0.71677117f), new Quaternion(-0.15726576f,0.43800910f,0.17060984f,0.86850895f)),
            new Pose(6, new Quaternion(-0.22663429f,0.84747741f,0.41767359f,-0.23657498f), new Quaternion(0.70700710f,0.17320606f,-0.09950251f,0.67840981f), new Quaternion(-0.12720259f,0.51710820f,0.17527745f,0.82806789f)),
            new Pose(7, new Quaternion(-0.29136288f,0.79313400f,0.46662175f,-0.26136232f), new Quaternion(0.73460542f,0.18119217f,-0.08647792f,0.64810944f), new Quaternion(-0.11298698f,0.54660489f,0.18705307f,0.80837379f)),
            new Pose(8, new Quaternion(-0.30289842f,0.80549286f,0.42936058f,-0.27401332f), new Quaternion(0.72468687f,0.16881654f,-0.10174107f,0.66028680f), new Quaternion(-0.10267589f,0.52850260f,0.17625686f,0.82406079f)),
            new Pose(9, new Quaternion(-0.31857673f,0.82473747f,0.37297506f,-0.28143663f), new Quaternion(0.72502013f,0.14751702f,-0.12464017f,0.66109710f), new Quaternion(-0.10691909f,0.50573898f,0.16454398f,0.84007242f)),
            new Pose(10, new Quaternion(-0.38212879f,0.80897221f,0.33883004f,-0.29109405f), new Quaternion(0.72874796f,0.14541367f,-0.12659476f,0.65708069f), new Quaternion(-0.12956866f,0.50585119f,0.15880441f,0.83791867f)),
            new Pose(11, new Quaternion(-0.43743576f,0.79343590f,0.30417847f,-0.29425308f), new Quaternion(0.72894444f,0.14651693f,-0.12537200f,0.65685208f), new Quaternion(-0.15705481f,0.50415905f,0.14607549f,0.83655208f)),
            new Pose(12, new Quaternion(-0.46454992f,0.78985829f,0.27442547f,-0.29156119f), new Quaternion(0.72869039f,0.14520958f,-0.12682240f,0.65714577f), new Quaternion(-0.17822261f,0.49611055f,0.12959522f,0.83983099f)),
            new Pose(13, new Quaternion(-0.46519104f,0.79689828f,0.25623655f,-0.28791189f), new Quaternion(0.72804190f,0.14192327f,-0.13046316f,0.65786939f), new Quaternion(-0.18996185f,0.48720678f,0.11407414f,0.84470773f)),
            new Pose(14, new Quaternion(-0.44463946f,0.80977736f,0.25349267f,-0.28687601f), new Quaternion(0.72742512f,0.13870615f,-0.13401785f,0.65852297f), new Quaternion(-0.19354291f,0.48324639f,0.10109392f,0.84781725f)),
            new Pose(15, new Quaternion(-0.40960267f,0.82193292f,0.26963348f,-0.28974076f), new Quaternion(0.72737423f,0.13865383f,-0.13407816f,0.65857794f), new Quaternion(-0.19313698f,0.48880941f,0.08968318f,0.84600260f)),
            new Pose(16, new Quaternion(-0.36398795f,0.83428151f,0.29626070f,-0.28933844f), new Quaternion(0.71544673f,0.14312583f,-0.13023410f,0.67133453f), new Quaternion(-0.18536175f,0.49997696f,0.08080765f,0.84210106f)),
            new Pose(17, new Quaternion(-0.31169749f,0.84622021f,0.32916424f,-0.28001239f), new Quaternion(0.68700480f,0.15368648f,-0.12128918f,0.69978126f), new Quaternion(-0.16964444f,0.51319383f,0.07959414f,0.83756649f)),
            new Pose(18, new Quaternion(-0.25311799f,0.85644781f,0.36856977f,-0.25804022f), new Quaternion(0.64756002f,0.17014915f,-0.10754410f,0.73494868f), new Quaternion(-0.14877412f,0.52519215f,0.09185574f,0.83282770f)),
            new Pose(19, new Quaternion(-0.18968932f,0.86328945f,0.41189130f,-0.22157357f), new Quaternion(0.60499260f,0.18959336f,-0.09223943f,0.76780870f), new Quaternion(-0.12764877f,0.53304661f,0.11889475f,0.82790769f)),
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
            new Pose(31, new Quaternion(-0.12022945f,0.84663797f,0.42216312f,0.30087760f), new Quaternion(0.45896842f,0.22944008f,-0.05906720f,0.85628051f), new Quaternion(-0.10065081f,0.52405343f,0.19638595f,0.82259953f)),
            new Pose(32, new Quaternion(-0.13451548f,0.85474255f,0.39100712f,0.31374223f), new Quaternion(0.37402856f,0.24080903f,-0.04767151f,0.89433834f), new Quaternion(-0.11683355f,0.53075882f,0.19193031f,0.81719505f)),
            new Pose(33, new Quaternion(-0.14613065f,0.85761131f,0.36742915f,0.32885329f), new Quaternion(0.28942255f,0.24959974f,-0.03659844f,0.92336077f), new Quaternion(-0.13635950f,0.53831027f,0.18766026f,0.81019243f)),
            new Pose(34, new Quaternion(-0.15022756f,0.85730504f,0.35195249f,0.34436782f), new Quaternion(0.22243472f,0.25584087f,-0.02775974f,0.94037101f), new Quaternion(-0.15504312f,0.54511011f,0.18161028f,0.80363816f)),
            new Pose(35, new Quaternion(-0.14710436f,0.85389973f,0.34938616f,0.35657378f), new Quaternion(0.18474459f,0.26109330f,-0.02243084f,0.94720462f), new Quaternion(-0.16998043f,0.55058373f,0.17294091f,0.79878386f)),
            new Pose(36, new Quaternion(-0.13838453f,0.84980893f,0.35595569f,0.36327683f), new Quaternion(0.17287900f,0.26503443f,-0.02036973f,0.94839584f), new Quaternion(-0.18088617f,0.55446423f,0.16174660f,0.79604500f)),
            new Pose(37, new Quaternion(-0.12885556f,0.84676759f,0.36658485f,0.36331314f), new Quaternion(0.17286968f,0.26506013f,-0.02035234f,0.94839073f), new Quaternion(-0.18703996f,0.55619238f,0.15461661f,0.79483319f)),
            new Pose(38, new Quaternion(-0.11985770f,0.84499168f,0.37390678f,0.36306599f), new Quaternion(0.17286763f,0.26505888f,-0.02035253f,0.94839145f), new Quaternion(-0.18998778f,0.55693016f,0.15104773f,0.79430348f)),
            new Pose(39, new Quaternion(-0.11275575f,0.84405026f,0.37943667f,0.36179154f), new Quaternion(0.17286801f,0.26505777f,-0.02036478f,0.94839143f), new Quaternion(-0.19146131f,0.55725248f,0.14917764f,0.79407699f)),
            new Pose(40, new Quaternion(-0.10821700f,0.84501878f,0.38138533f,0.35885592f), new Quaternion(0.17284208f,0.26506799f,-0.02035784f,0.94839345f), new Quaternion(-0.19285793f,0.55769659f,0.14744822f,0.79375018f)),
            new Pose(41, new Quaternion(-0.10808835f,0.84633864f,0.38442603f,0.35248326f), new Quaternion(0.17286395f,0.26505865f,-0.02036198f,0.94839198f), new Quaternion(-0.19241069f,0.55747344f,0.14796203f,0.79391985f)),
            new Pose(42, new Quaternion(-0.11022670f,0.84929042f,0.38582269f,0.34306954f), new Quaternion(0.17285681f,0.26505869f,-0.02036349f,0.94839324f), new Quaternion(-0.19214303f,0.55736499f,0.14830583f,0.79399667f)),
            new Pose(43, new Quaternion(-0.11420373f,0.85322682f,0.38675119f,0.33073405f), new Quaternion(0.17286118f,0.26505242f,-0.02036514f,0.94839416f), new Quaternion(-0.19157385f,0.55712746f,0.14897416f,0.79417577f)),
            new Pose(44, new Quaternion(-0.11991820f,0.85734004f,0.38805966f,0.31622364f), new Quaternion(0.17286230f,0.26505206f,-0.02036534f,0.94839405f), new Quaternion(-0.19006669f,0.55667745f,0.15087674f,0.79449423f)),
            new Pose(45, new Quaternion(-0.12692005f,0.86133604f,0.38967717f,0.30023861f), new Quaternion(0.17287295f,0.26504065f,-0.02036862f,0.94839523f), new Quaternion(-0.18687560f,0.55565777f,0.15470778f,0.79522793f)),
            new Pose(46, new Quaternion(-0.13273193f,0.86494913f,0.39199649f,0.28387320f), new Quaternion(0.17287816f,0.26503513f,-0.02037022f,0.94839579f), new Quaternion(-0.17983513f,0.55434546f,0.15782919f,0.79715142f)),
            new Pose(47, new Quaternion(-0.13528404f,0.86777276f,0.39601567f,0.26803033f), new Quaternion(0.17288470f,0.26503309f,-0.02037133f,0.94839514f), new Quaternion(-0.16581278f,0.55308179f,0.15809380f,0.80100749f)),
            new Pose(48, new Quaternion(-0.13572317f,0.86991406f,0.40239502f,0.25081267f), new Quaternion(0.17288327f,0.26503159f,-0.02037146f,0.94839582f), new Quaternion(-0.14427956f,0.54981881f,0.15627454f,0.80775055f)),
            new Pose(49, new Quaternion(-0.13614601f,0.87117981f,0.41166290f,0.23031210f), new Quaternion(0.17289269f,0.26503545f,-0.02037173f,0.94839302f), new Quaternion(-0.11571561f,0.54275758f,0.15420993f,0.81746156f)),
            new Pose(50, new Quaternion(-0.13595263f,0.87263519f,0.42121290f,0.20640831f), new Quaternion(0.17500247f,0.26493063f,-0.02062084f,0.94802989f), new Quaternion(-0.08388452f,0.53225715f,0.15055140f,0.82885463f)),
            new Pose(51, new Quaternion(-0.13494120f,0.87211765f,0.43569257f,0.17712612f), new Quaternion(0.19087254f,0.26243053f,-0.02283717f,0.94560899f), new Quaternion(-0.05228351f,0.52009101f,0.14556196f,0.83999017f)),
            new Pose(52, new Quaternion(-0.13293376f,0.86790139f,0.45720542f,0.14155917f), new Quaternion(0.22529084f,0.25564642f,-0.02812098f,0.93973302f), new Quaternion(-0.02290314f,0.50766272f,0.14036937f,0.84973552f)),
            new Pose(53, new Quaternion(-0.12884196f,0.86138941f,0.48067833f,0.10176630f), new Quaternion(0.27517100f,0.24461481f,-0.03662879f,0.92903329f), new Quaternion(0.00325502f,0.49569070f,0.13558369f,0.85784450f)),
            new Pose(54, new Quaternion(-0.12247773f,0.85397921f,0.50189563f,0.06180198f), new Quaternion(0.33593704f,0.23056854f,-0.04807901f,0.91196100f), new Quaternion(0.02617290f,0.48459207f,0.13324732f,0.86413579f)),
            new Pose(55, new Quaternion(-0.11497640f,0.84822517f,0.51628976f,0.02719134f), new Quaternion(0.39780213f,0.21505457f,-0.06120181f,0.88980859f), new Quaternion(0.04386396f,0.47501274f,0.13394184f,0.86861870f)),
            new Pose(56, new Quaternion(-0.10915500f,0.84548958f,0.52271125f,0.00234762f), new Quaternion(0.44889503f,0.20055849f,-0.07365634f,0.86766600f), new Quaternion(0.05309675f,0.46854125f,0.13669761f,0.87118517f)),
            new Pose(57, new Quaternion(-0.10760487f,0.84681161f,0.52077542f,-0.01114694f), new Quaternion(0.47865422f,0.19004006f,-0.08247725f,0.85321300f), new Quaternion(0.05207116f,0.46681745f,0.13888505f,0.87182625f)),
            new Pose(58, new Quaternion(-0.11171529f,0.85287822f,0.50983928f,-0.01350335f), new Quaternion(0.48227974f,0.18555311f,-0.08543178f,0.85186719f), new Quaternion(0.04166639f,0.47036115f,0.13806634f,0.87061012f)),
            new Pose(59, new Quaternion(-0.12118718f,0.86361124f,0.48934326f,-0.00569788f), new Quaternion(0.46117530f,0.18732204f,-0.08208622f,0.86341743f), new Quaternion(0.02430779f,0.47814932f,0.13396960f,0.86766036f)),
            new Pose(60, new Quaternion(-0.13541602f,0.87695616f,0.46097346f,0.01067050f), new Quaternion(0.42126071f,0.19455917f,-0.07355441f,0.88276605f), new Quaternion(0.00140303f,0.48886148f,0.12951298f,0.86269280f)),
            new Pose(61, new Quaternion(-0.15329534f,0.89025101f,0.42760560f,0.03327349f), new Quaternion(0.36957721f,0.20568790f,-0.06194856f,0.90402851f), new Quaternion(-0.02736532f,0.50104199f,0.12832946f,0.85541780f)),
            new Pose(62, new Quaternion(-0.17332919f,0.90102820f,0.39323066f,0.05894760f), new Quaternion(0.31370374f,0.21829606f,-0.04981733f,0.92274321f), new Quaternion(-0.06275462f,0.51290433f,0.13260169f,0.84581783f)),
            new Pose(63, new Quaternion(-0.19315163f,0.90770798f,0.36330870f,0.08225242f), new Quaternion(0.26309287f,0.22939834f,-0.03963032f,0.93626277f), new Quaternion(-0.10144791f,0.52205161f,0.14163718f,0.83493074f)),
            new Pose(64, new Quaternion(-0.20805280f,0.91029767f,0.34551136f,0.09324204f), new Quaternion(0.23102611f,0.23650863f,-0.03352259f,0.94316851f), new Quaternion(-0.13038602f,0.52655858f,0.15026702f,0.82653213f)),
            new Pose(65, new Quaternion(-0.212044f,0.909929f,0.347457f,0.079628f), new Quaternion(0.231106f,0.238777f,-0.032967f,0.942597f), new Quaternion(-0.13052f,0.526566f,0.150058f,0.826544f)),
        };
        // Grounded rise from low ready. The chest sinks over nine ticks.
        // Let the point rise as the elbow folds, dip past the belt, then
        // drive up. Keep the hand ahead of the chest in both camera views.
        // Carry the pommel outside the belt. Spread the wrist turn
        // from 5 to 8 across the forearm so the glove clears the cuff.
        // Rejoin the strike at age 14, before the first active frame.
        // Return to the shared follow-through at age 22.
        // Sink into the planted leg first. Raise the point from underneath the guard.
        static readonly Pose[] lowRise =
        {
            new Pose(0, new Quaternion(-0.11266646f,0.88186653f,0.44825639f,-0.09318743f), new Quaternion(0.45506969f,0.22078316f,-0.06347116f,0.86031261f), new Quaternion(-0.16089362f,0.51782526f,0.16726821f,0.82340245f)),
            new Pose(1, new Quaternion(-0.12041451f,0.87531697f,0.46612730f,-0.04523153f), new Quaternion(0.44327591f,0.21564593f,-0.06526093f,0.86760839f), new Quaternion(-0.08493703f,0.61967790f,0.13710206f,0.76810678f)),
            new Pose(2, new Quaternion(-0.13370978f,0.87024831f,0.47404217f,0.00857844f), new Quaternion(0.42536457f,0.20824720f,-0.06731531f,0.87816100f), new Quaternion(-0.03019600f,0.71777611f,0.11169985f,0.68659217f)),
            new Pose(3, new Quaternion(-0.13371869f,0.83981979f,0.52131305f,0.07109667f), new Quaternion(0.46957700f,0.21237838f,-0.06909616f,0.85417714f), new Quaternion(0.00370301f,0.80080645f,0.16011404f,0.57711247f)),
            new Pose(4, new Quaternion(-0.12699337f,0.80521609f,0.56340853f,0.13442677f), new Quaternion(0.50208626f,0.21475227f,-0.06794222f,0.83496988f), new Quaternion(0.01670101f,0.86174254f,0.19800469f,0.46681368f)),
            new Pose(5, new Quaternion(-0.11248458f,0.77254307f,0.59116031f,0.20261765f), new Quaternion(0.51975553f,0.22067220f,-0.06492897f,0.82276497f), new Quaternion(0.00146542f,0.90283335f,0.22644015f,0.36553338f)),
            new Pose(6, new Quaternion(-0.09893874f,0.74416243f,0.60761729f,0.25929642f), new Quaternion(0.54522435f,0.22495684f,-0.06424359f,0.80498298f), new Quaternion(-0.02532019f,0.92393722f,0.24024955f,0.29661265f)),
            new Pose(7, new Quaternion(-0.09801285f,0.72336608f,0.62079579f,0.28591534f), new Quaternion(0.58385483f,0.21782686f,-0.06871569f,0.77906556f), new Quaternion(-0.04183362f,0.93237432f,0.23921673f,0.26777498f)),
            new Pose(8, new Quaternion(-0.11343874f,0.71355425f,0.63167783f,0.28098952f), new Quaternion(0.60959220f,0.20518440f,-0.07763732f,0.76175400f), new Quaternion(-0.04927241f,0.92894181f,0.23755287f,0.27965690f)),
            new Pose(9, new Quaternion(-0.12796376f,0.71592680f,0.64913457f,0.22293141f), new Quaternion(0.64407426f,0.18431831f,-0.09375974f,0.73648097f), new Quaternion(-0.06659242f,0.90619396f,0.23325772f,0.34636513f)),
            new Pose(10, new Quaternion(-0.11824966f,0.71700828f,0.67229042f,0.14121519f), new Quaternion(0.68478299f,0.15669967f,-0.11759278f,0.70191838f), new Quaternion(-0.09908066f,0.86009333f,0.22140176f,0.44878028f)),
            new Pose(11, new Quaternion(-0.08938935f,0.72341982f,0.68139566f,0.06613064f), new Quaternion(0.70451504f,0.12769217f,-0.14637962f,0.68258793f), new Quaternion(-0.13407862f,0.79515770f,0.20251721f,0.55563831f)),
            new Pose(12, new Quaternion(-0.07081446f,0.76313153f,0.64229104f,0.00881994f), new Quaternion(0.66951715f,0.10779720f,-0.16415003f,0.71636674f), new Quaternion(-0.15893671f,0.70911338f,0.18502715f,0.66156050f)),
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

        // Stay high for the back edge of the arc, then settle outwards.
        static readonly Pose[] up =
        {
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
            new Pose(24, new Quaternion(-0.43534277f,0.72555574f,0.53157402f,0.03840071f), new Quaternion(0.62773857f,0.16630740f,-0.10924542f,0.75256334f), new Quaternion(-0.08990911f,0.52404054f,0.18007986f,0.82756819f)),
            new Pose(25, new Quaternion(-0.47307336f,0.71099382f,0.52012959f,0.01243322f), new Quaternion(0.58397155f,0.16323347f,-0.10824252f,0.78779161f), new Quaternion(-0.08600304f,0.52405076f,0.15898038f,0.83228572f)),
            new Pose(26, new Quaternion(-0.49926549f,0.71094747f,0.49508208f,-0.01346824f), new Quaternion(0.53626109f,0.15917129f,-0.10659890f,0.82202507f), new Quaternion(-0.08466783f,0.51922805f,0.14010158f,0.83881174f)),
            new Pose(27, new Quaternion(-0.51041538f,0.72644399f,0.45888030f,-0.03441141f), new Quaternion(0.48503335f,0.15025783f,-0.10632994f,0.85490302f), new Quaternion(-0.08601742f,0.50633774f,0.11759179f,0.84993839f)),
            new Pose(28, new Quaternion(-0.53417223f,0.72432304f,0.43339000f,-0.04678965f), new Quaternion(0.44423076f,0.15102416f,-0.09868171f,0.87756063f), new Quaternion(-0.09780976f,0.49827745f,0.10454689f,0.85511565f)),
            new Pose(29, new Quaternion(-0.55257682f,0.72349818f,0.41024197f,-0.05395155f), new Quaternion(0.41146251f,0.15264014f,-0.09193879f,0.89383827f), new Quaternion(-0.11214452f,0.48664932f,0.09278101f,0.86138710f)),
            new Pose(30, new Quaternion(-0.55654828f,0.73405242f,0.38381606f,-0.06408041f), new Quaternion(0.38737318f,0.14877922f,-0.08944614f,0.90543147f), new Quaternion(-0.12170182f,0.46674795f,0.07808713f,0.87248921f)),
            new Pose(31, new Quaternion(-0.55884572f,0.74498630f,0.35646561f,-0.07496099f), new Quaternion(0.36441117f,0.14533449f,-0.08575965f,0.91582076f), new Quaternion(-0.13108061f,0.44342902f,0.06510612f,0.88427924f)),
            new Pose(32, new Quaternion(-0.55822317f,0.75828871f,0.32604894f,-0.08412614f), new Quaternion(0.33683878f,0.14155486f,-0.08133937f,0.92730026f), new Quaternion(-0.13893396f,0.41781475f,0.05113232f,0.89638925f)),
            new Pose(33, new Quaternion(-0.55508471f,0.76968137f,0.30098968f,-0.09421657f), new Quaternion(0.31436494f,0.13739535f,-0.07828027f,0.93603921f), new Quaternion(-0.14499937f,0.39300008f,0.03959159f,0.90717067f)),
            new Pose(34, new Quaternion(-0.55206001f,0.77675434f,0.28497220f,-0.10331162f), new Quaternion(0.29914533f,0.13328340f,-0.07606424f,0.94178652f), new Quaternion(-0.15167277f,0.37204010f,0.03282978f,0.91515230f)),
            new Pose(35, new Quaternion(-0.54846729f,0.78234319f,0.27471711f,-0.10795032f), new Quaternion(0.28327289f,0.12972318f,-0.07338610f,0.94738738f), new Quaternion(-0.16028015f,0.35515605f,0.02795618f,0.92053946f)),
            new Pose(36, new Quaternion(-0.54282847f,0.78812014f,0.26982944f,-0.10675188f), new Quaternion(0.26502674f,0.12676001f,-0.06982173f,0.95331928f), new Quaternion(-0.17114880f,0.34311190f,0.02496887f,0.92323284f)),
            new Pose(37, new Quaternion(-0.53394355f,0.79457913f,0.27145149f,-0.09930949f), new Quaternion(0.24547668f,0.12438970f,-0.06555616f,0.95915108f), new Quaternion(-0.18421970f,0.33722924f,0.02524751f,0.92287708f)),
            new Pose(38, new Quaternion(-0.52157892f,0.80180840f,0.27834799f,-0.08706958f), new Quaternion(0.22421341f,0.12336020f,-0.06031323f,0.96481756f), new Quaternion(-0.19931336f,0.33612005f,0.02725966f,0.92008391f)),
            new Pose(39, new Quaternion(-0.50708428f,0.80864668f,0.28998594f,-0.06974403f), new Quaternion(0.20438896f,0.12550149f,-0.05459725f,0.96927482f), new Quaternion(-0.21573698f,0.33974477f,0.03358199f,0.91482419f)),
            new Pose(40, new Quaternion(-0.48854664f,0.81576847f,0.30597762f,-0.04713463f), new Quaternion(0.18815904f,0.13222708f,-0.04894131f,0.97196549f), new Quaternion(-0.22891311f,0.34961625f,0.04591539f,0.90733624f)),
            new Pose(41, new Quaternion(-0.46260023f,0.82440730f,0.32539340f,-0.02174327f), new Quaternion(0.17616314f,0.14458591f,-0.04350390f,0.97271212f), new Quaternion(-0.23362290f,0.36532421f,0.06142934f,0.89899110f)),
            new Pose(42, new Quaternion(-0.42932755f,0.83413697f,0.34623630f,0.00371457f), new Quaternion(0.16966948f,0.16073042f,-0.03898225f,0.97152374f), new Quaternion(-0.22970679f,0.38610099f,0.07815772f,0.88997314f)),
            new Pose(43, new Quaternion(-0.39280859f,0.84418100f,0.36399773f,0.02378044f), new Quaternion(0.17017910f,0.17445228f,-0.03653659f,0.96915972f), new Quaternion(-0.22416495f,0.40984168f,0.09294173f,0.87928477f)),
            new Pose(44, new Quaternion(-0.35928172f,0.85276462f,0.37763668f,0.03316164f), new Quaternion(0.17617590f,0.18183038f,-0.03638681f,0.96673459f), new Quaternion(-0.21868487f,0.43345333f,0.10512909f,0.86789574f)),
            new Pose(45, new Quaternion(-0.32956311f,0.85734750f,0.39444395f,0.02752065f), new Quaternion(0.20098942f,0.18340661f,-0.04101184f,0.96139654f), new Quaternion(-0.21333249f,0.45592913f,0.11553416f,0.85631170f)),
            new Pose(46, new Quaternion(-0.30010303f,0.85897796f,0.41471864f,0.01017291f), new Quaternion(0.23959690f,0.18144932f,-0.04898797f,0.95250703f), new Quaternion(-0.19999971f,0.47723000f,0.12096964f,0.84712336f)),
            new Pose(47, new Quaternion(-0.26991474f,0.85842156f,0.43610921f,-0.00819803f), new Quaternion(0.27758788f,0.17956642f,-0.05671918f,0.94206359f), new Quaternion(-0.17470780f,0.49725287f,0.12149752f,0.84110351f)),
            new Pose(48, new Quaternion(-0.242715f,0.858513f,0.451414f,-0.016437f), new Quaternion(0.299788f,0.181158f,-0.060256f,0.934708f), new Quaternion(-0.148884f,0.512732f,0.122184f,0.836666f)),
            new Pose(50, new Quaternion(-0.206072f,0.865852f,0.455841f,0.006537f), new Quaternion(0.28348f,0.200019f,-0.051399f,0.936477f), new Quaternion(-0.137012f,0.526895f,0.139942f,0.827059f)),
        };
        // Drop diagonally, skim the floor in front, then lift the guard.
        static readonly Pose[] down =
        {
            new Pose(0, new Quaternion(-0.16593234f,0.89119190f,0.42124304f,-0.02824445f), new Quaternion(0.38520439f,0.22927122f,-0.05347949f,0.89229605f), new Quaternion(-0.13112329f,0.51924953f,0.17693662f,0.82576028f)),
            new Pose(1, new Quaternion(-0.15489796f,0.91346722f,0.36362826f,-0.09674061f), new Quaternion(0.36596326f,0.22652457f,-0.05263546f,0.90110322f), new Quaternion(-0.10920264f,0.50838144f,0.15076171f,0.84076989f)),
            new Pose(2, new Quaternion(-0.14252694f,0.92786010f,0.30287569f,-0.16440199f), new Quaternion(0.34655524f,0.22367461f,-0.05176743f,0.90949946f), new Quaternion(-0.08711719f,0.49674617f,0.12435930f,0.85451074f)),
            new Pose(3, new Quaternion(-0.13649036f,0.93176043f,0.27436450f,-0.19472288f), new Quaternion(0.33768064f,0.22234537f,-0.05136504f,0.91317904f), new Quaternion(-0.07703288f,0.49120852f,0.11229376f,0.86033147f)),
            new Pose(4, new Quaternion(-0.13119913f,0.91820157f,0.28121910f,-0.24618791f), new Quaternion(0.36153270f,0.20237652f,-0.06224343f,0.90799978f), new Quaternion(-0.04912830f,0.48406782f,0.10254387f,0.86761138f)),
            new Pose(5, new Quaternion(-0.13654272f,0.90079057f,0.28720958f,-0.29570779f), new Quaternion(0.38246618f,0.17575784f,-0.07675846f,0.90384564f), new Quaternion(-0.02730061f,0.47953028f,0.09857261f,0.87154393f)),
            new Pose(6, new Quaternion(-0.16026215f,0.89283939f,0.27088556f,-0.32214109f), new Quaternion(0.37892910f,0.15043849f,-0.08703553f,0.90895864f), new Quaternion(-0.02300655f,0.47957805f,0.10016009f,0.87146059f)),
            new Pose(7, new Quaternion(-0.18236096f,0.89434962f,0.24855772f,-0.32419484f), new Quaternion(0.36314450f,0.12746384f,-0.09344495f,0.91823041f), new Quaternion(-0.02447605f,0.48173485f,0.10450377f,0.86971916f)),
            new Pose(8, new Quaternion(-0.19686168f,0.90152937f,0.23416176f,-0.30603682f), new Quaternion(0.35257937f,0.10872613f,-0.09859904f,0.92419946f), new Quaternion(-0.02360255f,0.48444793f,0.11212400f,0.86728388f)),
            new Pose(9, new Quaternion(-0.20977041f,0.91195598f,0.22673991f,-0.27004016f), new Quaternion(0.35020106f,0.09670908f,-0.10287721f,0.92597130f), new Quaternion(-0.02080805f,0.48558363f,0.12349710f,0.86517283f)),
            new Pose(10, new Quaternion(-0.21547847f,0.92685942f,0.22206511f,-0.21257404f), new Quaternion(0.34258339f,0.09334965f,-0.10210750f,0.92924513f), new Quaternion(-0.02069828f,0.48340507f,0.13758629f,0.86426913f)),
            new Pose(11, new Quaternion(-0.20352735f,0.94305976f,0.22416882f,-0.13770707f), new Quaternion(0.32052048f,0.10024553f,-0.09329426f,0.93729058f), new Quaternion(-0.02625233f,0.47752000f,0.15296591f,0.86480454f)),
            new Pose(12, new Quaternion(-0.17974840f,0.95276766f,0.23855310f,-0.05492464f), new Quaternion(0.28676476f,0.11909535f,-0.07774216f,0.94738505f), new Quaternion(-0.04199895f,0.46977961f,0.17168304f,0.86490932f)),
            new Pose(13, new Quaternion(-0.15002917f,0.94975204f,0.27379125f,0.02237525f), new Quaternion(0.25414085f,0.14468299f,-0.06200989f,0.95427147f), new Quaternion(-0.06235580f,0.45873169f,0.19092437f,0.86557777f)),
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
            new Pose(26, new Quaternion(-0.22968231f,0.82607697f,0.48022153f,0.18501394f), new Quaternion(0.33251110f,0.17970086f,-0.06656917f,0.92342434f), new Quaternion(-0.12815037f,0.44252881f,0.18765046f,0.86748663f)),
            new Pose(27, new Quaternion(-0.24670406f,0.85791820f,0.42327604f,0.15476066f), new Quaternion(0.25930331f,0.15369708f,-0.06061939f,0.95155887f), new Quaternion(-0.15277858f,0.40813582f,0.17175662f,0.88350638f)),
            new Pose(28, new Quaternion(-0.26094864f,0.88130693f,0.37307289f,0.12657216f), new Quaternion(0.20619426f,0.12222783f,-0.05555060f,0.96925663f), new Quaternion(-0.17500553f,0.37938576f,0.15450342f,0.89530341f)),
            new Pose(29, new Quaternion(-0.27014172f,0.89602466f,0.33811635f,0.09919973f), new Quaternion(0.17599479f,0.08937041f,-0.05393494f,0.97884104f), new Quaternion(-0.19505649f,0.35773500f,0.13554919f,0.90310855f)),
            new Pose(30, new Quaternion(-0.27449059f,0.90248357f,0.32279443f,0.07734386f), new Quaternion(0.16472628f,0.05925499f,-0.05634516f,0.98294421f), new Quaternion(-0.21189243f,0.34578833f,0.11523839f,0.90678120f)),
            new Pose(31, new Quaternion(-0.27567810f,0.90191400f,0.32535543f,0.06853143f), new Quaternion(0.16328909f,0.03576309f,-0.06022737f,0.98408858f), new Quaternion(-0.22247697f,0.34643532f,0.09683141f,0.90615134f)),
            new Pose(32, new Quaternion(-0.27653218f,0.89631023f,0.33859015f,0.07426065f), new Quaternion(0.16254210f,0.02366592f,-0.06223183f,0.98445274f), new Quaternion(-0.22781586f,0.35604219f,0.08347753f,0.90242196f)),
            new Pose(33, new Quaternion(-0.27670047f,0.88649583f,0.35883047f,0.09382264f), new Quaternion(0.16266556f,0.02588056f,-0.06187947f,0.98439882f), new Quaternion(-0.23032375f,0.37246048f,0.07635533f,0.89576449f)),
            new Pose(34, new Quaternion(-0.27496621f,0.87142920f,0.38599207f,0.12654977f), new Quaternion(0.16382738f,0.04264228f,-0.05873744f,0.98381509f), new Quaternion(-0.23144539f,0.39653060f,0.07288445f,0.88537245f)),
            new Pose(35, new Quaternion(-0.26944515f,0.85182015f,0.41679563f,0.16758029f), new Quaternion(0.16552990f,0.07187328f,-0.05385017f,0.98210704f), new Quaternion(-0.23193840f,0.42566140f,0.07120253f,0.87174948f)),
            new Pose(36, new Quaternion(-0.26071086f,0.82832032f,0.44886906f,0.21078868f), new Quaternion(0.16732633f,0.10892400f,-0.04792568f,0.97869331f), new Quaternion(-0.23213513f,0.45687356f,0.07060892f,0.85580033f)),
            new Pose(37, new Quaternion(-0.25473471f,0.80419801f,0.47921959f,0.24233111f), new Quaternion(0.16890933f,0.14253996f,-0.04208859f,0.97436161f), new Quaternion(-0.23128665f,0.48297546f,0.07323197f,0.84135502f)),
            new Pose(38, new Quaternion(-0.25480517f,0.78200453f,0.50716990f,0.25753045f), new Quaternion(0.16991272f,0.16688295f,-0.03784834f,0.97048815f), new Quaternion(-0.22867268f,0.50182946f,0.08106193f,0.83024392f)),
            new Pose(39, new Quaternion(-0.26141466f,0.76477242f,0.53006676f,0.25654384f), new Quaternion(0.17042924f,0.18073499f,-0.03547277f,0.96800332f), new Quaternion(-0.22473144f,0.51351414f,0.09139547f,0.82307100f)),
            new Pose(40, new Quaternion(-0.27522076f,0.75360173f,0.54586027f,0.24160822f), new Quaternion(0.17064767f,0.18666388f,-0.03443473f,0.96687653f), new Quaternion(-0.22042306f,0.51885199f,0.10142481f,0.81970683f)),
            new Pose(41, new Quaternion(-0.29467566f,0.74681756f,0.55621334f,0.21460779f), new Quaternion(0.17668533f,0.18812239f,-0.03533546f,0.96547588f), new Quaternion(-0.21694060f,0.52082473f,0.10853582f,0.81847318f)),
            new Pose(42, new Quaternion(-0.31364979f,0.74155794f,0.56454778f,0.18166299f), new Quaternion(0.19189758f,0.19133922f,-0.03758754f,0.96184812f), new Quaternion(-0.20947383f,0.52344197f,0.11405502f,0.81799797f)),
            new Pose(43, new Quaternion(-0.32679646f,0.73658391f,0.57318994f,0.14866574f), new Quaternion(0.21519042f,0.19924929f,-0.03993321f,0.95519534f), new Quaternion(-0.19462492f,0.52774086f,0.11951289f,0.81812432f)),
            new Pose(44, new Quaternion(-0.33282930f,0.73131278f,0.58321911f,0.11942257f), new Quaternion(0.24334950f,0.21013373f,-0.04192705f,0.94597408f), new Quaternion(-0.17502239f,0.53184349f,0.12525987f,0.81903579f)),
            new Pose(45, new Quaternion(-0.33235910f,0.72607920f,0.59408481f,0.09700338f), new Quaternion(0.27219616f,0.22130423f,-0.04322509f,0.93544924f), new Quaternion(-0.15548017f,0.53417695f,0.13223517f,0.82036258f)),
            new Pose(46, new Quaternion(-0.32578359f,0.72162745f,0.60539355f,0.08134817f), new Quaternion(0.30186496f,0.23040836f,-0.04380327f,0.92405130f), new Quaternion(-0.13757987f,0.53424645f,0.14167515f,0.82193714f)),
            new Pose(47, new Quaternion(-0.31480020f,0.71934390f,0.61513628f,0.07108123f), new Quaternion(0.33039223f,0.23642707f,-0.04490375f,0.91264827f), new Quaternion(-0.12365389f,0.53259641f,0.15363337f,0.82307203f)),
            new Pose(48, new Quaternion(-0.30070473f,0.72061966f,0.62162171f,0.06221266f), new Quaternion(0.35774856f,0.23868739f,-0.04712808f,0.90156710f), new Quaternion(-0.11357917f,0.52978267f,0.16676400f,0.82378387f)),
            new Pose(49, new Quaternion(-0.28626235f,0.72568946f,0.62341150f,0.05278998f), new Quaternion(0.38182088f,0.23804111f,-0.04948974f,0.89168381f), new Quaternion(-0.10776861f,0.52677746f,0.17964697f,0.82378298f)),
            new Pose(50, new Quaternion(-0.27253774f,0.73415750f,0.62055443f,0.04059746f), new Quaternion(0.39970000f,0.23642343f,-0.05163585f,0.88412534f), new Quaternion(-0.10426027f,0.52444353f,0.19081843f,0.82321146f)),
            new Pose(51, new Quaternion(-0.261155f,0.746797f,0.611152f,0.024191f), new Quaternion(0.406448f,0.236088f,-0.052308f,0.881094f), new Quaternion(-0.100431f,0.524029f,0.196725f,0.822561f)),
            new Pose(52, new Quaternion(-0.246679f,0.76583f,0.593841f,0.002425f), new Quaternion(0.410461f,0.235615f,-0.052824f,0.879327f), new Quaternion(-0.100067f,0.523988f,0.197287f,0.822497f)),
        };
        // Draw the hilt back before the long step and let the point lead the recovery.
        static readonly Pose[] forward =
        {
            new Pose(0, new Quaternion(-0.16331431f,0.89259783f,0.41421130f,-0.07089815f), new Quaternion(0.42079142f,0.23011089f,-0.05592391f,0.87570319f), new Quaternion(-0.15880594f,0.44893792f,0.17860106f,0.86100934f)),
            new Pose(1, new Quaternion(-0.14712904f,0.90275958f,0.34746680f,-0.20650670f), new Quaternion(0.46974235f,0.22887701f,-0.05963360f,0.85052999f), new Quaternion(-0.18842464f,0.30078297f,0.15610565f,0.92176829f)),
            new Pose(2, new Quaternion(-0.13697220f,0.89954796f,0.30808034f,-0.27773835f), new Quaternion(0.49551739f,0.22792360f,-0.06155661f,0.83589720f), new Quaternion(-0.20230968f,0.21737500f,0.14220176f,0.94424444f)),
            new Pose(3, new Quaternion(0.10192633f,-0.88488389f,-0.27692442f,0.36042251f), new Quaternion(0.56094869f,0.21860262f,-0.06855946f,0.79551811f), new Quaternion(-0.22230796f,0.11797498f,0.08411434f,0.96415033f)),
            new Pose(4, new Quaternion(0.04000047f,-0.85268306f,-0.25932956f,0.45175185f), new Quaternion(0.62260720f,0.20553311f,-0.07678188f,0.75114643f), new Quaternion(-0.21654463f,0.01731503f,0.04638916f,0.97501624f)),
            new Pose(5, new Quaternion(-0.00119607f,-0.80893678f,-0.23481330f,0.53896434f), new Quaternion(0.65657629f,0.20096558f,-0.07823246f,0.72277250f), new Quaternion(-0.19270092f,-0.06865155f,0.04111977f,0.97798900f)),
            new Pose(6, new Quaternion(-0.00688310f,-0.77013928f,-0.18490321f,0.61044977f), new Quaternion(0.65150986f,0.20316694f,-0.07673729f,0.72689028f), new Quaternion(-0.16471361f,-0.14057986f,0.06423076f,0.97415663f)),
            new Pose(7, new Quaternion(0.00259762f,-0.73964360f,-0.13110244f,0.66010056f), new Quaternion(0.63147863f,0.20098884f,-0.08008185f,0.74459729f), new Quaternion(-0.14877320f,-0.20361768f,0.10231950f,0.96225625f)),
            new Pose(8, new Quaternion(-0.00114998f,0.70710628f,0.10637330f,-0.69905944f), new Quaternion(0.63536338f,0.17296326f,-0.10377899f,0.74540392f), new Quaternion(-0.15850723f,-0.24957658f,0.13769796f,0.94531807f)),
            new Pose(9, new Quaternion(0.00442104f,0.68588538f,0.09022142f,-0.72208157f), new Quaternion(0.64665354f,0.13107013f,-0.14057795f,0.73817183f), new Quaternion(-0.17545439f,-0.27988402f,0.15646373f,0.93080599f)),
            new Pose(10, new Quaternion(0.01389808f,0.67829881f,0.07206127f,-0.73111199f), new Quaternion(0.64990517f,0.08922240f,-0.17908690f,0.73320565f), new Quaternion(-0.18600004f,-0.30580167f,0.15571992f,0.92067401f)),
            new Pose(11, new Quaternion(0.02762957f,0.67711648f,0.05122136f,-0.73357089f), new Quaternion(0.64036282f,0.05145216f,-0.21223302f,0.73637306f), new Quaternion(-0.19262137f,-0.33380839f,0.14747586f,0.91088959f)),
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
            new Pose(25, new Quaternion(-0.07985699f,0.92605451f,0.21937704f,-0.29651242f), new Quaternion(0.22687356f,0.25692173f,-0.02798404f,0.93900826f), new Quaternion(-0.15105468f,0.51797426f,0.15763926f,0.82706409f)),
            new Pose(26, new Quaternion(-0.08152012f,0.93290255f,0.25503923f,-0.24083667f), new Quaternion(0.22254299f,0.26230347f,-0.02622292f,0.93860741f), new Quaternion(-0.14326630f,0.53060361f,0.19581387f,0.81215239f)),
            new Pose(27, new Quaternion(-0.08222297f,0.94006915f,0.26385949f,-0.19971867f), new Quaternion(0.21873699f,0.26258271f,-0.02576245f,0.93943640f), new Quaternion(-0.14919446f,0.55036541f,0.19165342f,0.79881656f)),
            new Pose(28, new Quaternion(-0.08317936f,0.94387990f,0.26111654f,-0.18436398f), new Quaternion(0.21649107f,0.26275260f,-0.02549138f,0.93991642f), new Quaternion(-0.15892065f,0.55981036f,0.18367550f,0.79222465f)),
            new Pose(29, new Quaternion(-0.08105458f,0.94568996f,0.25852901f,-0.17962018f), new Quaternion(0.21758990f,0.26271619f,-0.02561366f,0.93966951f), new Quaternion(-0.16437163f,0.56767371f,0.17900792f,0.78656512f)),
            new Pose(30, new Quaternion(-0.07620880f,0.94594948f,0.25775902f,-0.18147201f), new Quaternion(0.22549302f,0.26224954f,-0.02653697f,0.93790930f), new Quaternion(-0.16594534f,0.57453532f,0.17766937f,0.78154009f)),
            new Pose(31, new Quaternion(-0.07192165f,0.94511987f,0.25695322f,-0.18854904f), new Quaternion(0.23685869f,0.26155489f,-0.02786367f,0.93525965f), new Quaternion(-0.16739942f,0.57847584f,0.17640922f,0.77860319f)),
            new Pose(32, new Quaternion(-0.07124479f,0.94382431f,0.25769063f,-0.19420451f), new Quaternion(0.24669533f,0.26091763f,-0.02901218f,0.93285674f), new Quaternion(-0.16857591f,0.58218842f,0.17537386f,0.77581107f)),
            new Pose(33, new Quaternion(-0.07642249f,0.94238524f,0.26047276f,-0.19550856f), new Quaternion(0.24966604f,0.26065999f,-0.02937483f,0.93212679f), new Quaternion(-0.16963580f,0.58455762f,0.17460554f,0.77396963f)),
            new Pose(34, new Quaternion(-0.08816046f,0.93989116f,0.26548629f,-0.19582997f), new Quaternion(0.24207904f,0.26112876f,-0.02476314f,0.93412863f), new Quaternion(-0.17204630f,0.57838022f,0.17227783f,0.77858638f)),
            new Pose(35, new Quaternion(-0.10282414f,0.93707102f,0.27646996f,-0.18678724f), new Quaternion(0.22985522f,0.26193120f,-0.01961343f,0.93710935f), new Quaternion(-0.17491366f,0.57113363f,0.16941554f,0.78390686f)),
            new Pose(36, new Quaternion(-0.11793289f,0.93197193f,0.29892671f,-0.16781830f), new Quaternion(0.22351899f,0.26244597f,-0.01513279f,0.93857998f), new Quaternion(-0.17848249f,0.56648706f,0.16537092f,0.78733022f)),
            new Pose(37, new Quaternion(-0.12443709f,0.92528787f,0.33677078f,-0.12224245f), new Quaternion(0.22448649f,0.26233588f,-0.02450565f,0.93818185f), new Quaternion(-0.17950852f,0.58279880f,0.16453267f,0.77527495f)),
            new Pose(38, new Quaternion(-0.13141294f,0.91245946f,0.37993234f,-0.07615629f), new Quaternion(0.22403289f,0.26227897f,-0.03372310f,0.93802013f), new Quaternion(-0.17890890f,0.59813160f,0.16529855f,0.76348319f)),
            new Pose(39, new Quaternion(-0.15126625f,0.89935895f,0.40712840f,-0.05018439f), new Quaternion(0.20622474f,0.26325799f,-0.03237283f,0.94186973f), new Quaternion(-0.18209695f,0.59478259f,0.16164292f,0.76612397f)),
            new Pose(40, new Quaternion(-0.17725808f,0.89135234f,0.41604470f,-0.03126312f), new Quaternion(0.18233895f,0.26432745f,-0.03031740f,0.94655394f), new Quaternion(-0.18523316f,0.59022055f,0.15748739f,0.76975717f)),
            new Pose(41, new Quaternion(-0.20218821f,0.88673136f,0.41530002f,-0.01879679f), new Quaternion(0.17050607f,0.26445987f,-0.03580835f,0.94852855f), new Quaternion(-0.18820792f,0.59005527f,0.15374897f,0.76991806f)),
            new Pose(42, new Quaternion(-0.22811876f,0.88202358f,0.41209588f,-0.01316131f), new Quaternion(0.16908828f,0.26416013f,-0.04254549f,0.94858761f), new Quaternion(-0.19152852f,0.58970990f,0.14950558f,0.77019942f)),
            new Pose(43, new Quaternion(-0.26136507f,0.87588764f,0.40507912f,-0.02049506f), new Quaternion(0.16933259f,0.26149026f,-0.04141759f,0.94933340f), new Quaternion(-0.19664170f,0.57887024f,0.14245692f,0.77842618f)),
            new Pose(44, new Quaternion(-0.29473986f,0.87024035f,0.39206686f,-0.04575726f), new Quaternion(0.16881688f,0.24178360f,-0.04330290f,0.95455037f), new Quaternion(-0.20177105f,0.56324903f,0.13501584f,0.78981624f)),
            new Pose(45, new Quaternion(-0.32553326f,0.86269893f,0.37665777f,-0.08892460f), new Quaternion(0.17639996f,0.20365750f,-0.04992417f,0.96172462f), new Quaternion(-0.20550529f,0.54508769f,0.12910165f,0.80248349f)),
            new Pose(46, new Quaternion(-0.34702626f,0.85223315f,0.36459492f,-0.14262531f), new Quaternion(0.20397807f,0.15659245f,-0.06299872f,0.96431474f), new Quaternion(-0.20745464f,0.52607663f,0.12575608f,0.81510206f)),
            new Pose(47, new Quaternion(-0.35829482f,0.83796468f,0.36330849f,-0.19351217f), new Quaternion(0.24484233f,0.11216168f,-0.07876250f,0.95982731f), new Quaternion(-0.20368990f,0.50838824f,0.12828194f,0.82679838f)),
            new Pose(48, new Quaternion(-0.36430958f,0.82060188f,0.37592737f,-0.22928085f), new Quaternion(0.28361682f,0.07669417f,-0.09385070f,0.95124737f), new Quaternion(-0.19350718f,0.49585597f,0.13843996f,0.83517436f)),
            new Pose(50, new Quaternion(-0.38140058f,0.77643490f,0.43181384f,-0.25538060f), new Quaternion(0.32967807f,0.02213693f,-0.11442612f,0.93687192f), new Quaternion(-0.16186860f,0.49166830f,0.17452722f,0.83761631f)),
            new Pose(51, new Quaternion(-0.37987953f,0.76411080f,0.45734522f,-0.25032296f), new Quaternion(0.34012376f,0.02088806f,-0.13088915f,0.93099278f), new Quaternion(-0.18094740f,0.49243254f,0.16262795f,0.83565566f)),
        };
        // Close the elbow, cut on the retreat, leave a high guard on the way out.
        static readonly Pose[] back =
        {
            new Pose(0, new Quaternion(-0.16327855f,0.91211612f,0.36653103f,-0.08390062f), new Quaternion(0.32006717f,0.18507593f,-0.06246531f,0.92703937f), new Quaternion(-0.15837882f,0.49818348f,0.17948925f,0.83337445f)),
            new Pose(1, new Quaternion(-0.16182300f,0.94314143f,0.28574196f,-0.05146941f), new Quaternion(0.26794647f,0.21201558f,-0.04535008f,0.93872118f), new Quaternion(-0.10975069f,0.52946992f,0.14990894f,0.82773408f)),
            new Pose(2, new Quaternion(-0.15345103f,0.94607404f,0.28402372f,-0.02696693f), new Quaternion(0.26667469f,0.24670981f,-0.03506895f,0.93101506f), new Quaternion(-0.04366564f,0.55596701f,0.14293843f,0.81765677f)),
            new Pose(3, new Quaternion(-0.18433031f,0.92920693f,0.31235212f,-0.07094349f), new Quaternion(0.26337776f,0.25952457f,-0.03102804f,0.92860994f), new Quaternion(-0.01771758f,0.56806496f,0.14482034f,0.80994775f)),
            new Pose(4, new Quaternion(-0.18613049f,0.92397940f,0.29270957f,-0.16105469f), new Quaternion(0.25097945f,0.24685007f,-0.03324085f,0.93539799f), new Quaternion(0.01045654f,0.55463050f,0.11211353f,0.82444298f)),
            new Pose(5, new Quaternion(-0.18586772f,0.90338330f,0.28493361f,-0.26108361f), new Quaternion(0.26046707f,0.22806412f,-0.03963793f,0.93732198f), new Quaternion(0.02841668f,0.53654870f,0.08859255f,0.83872483f)),
            new Pose(6, new Quaternion(-0.19370564f,0.87768127f,0.27558573f,-0.34089034f), new Quaternion(0.27060675f,0.21040395f,-0.04622762f,0.93827777f), new Quaternion(0.02848894f,0.52180991f,0.07609453f,0.84918339f)),
            new Pose(7, new Quaternion(-0.19824381f,0.86013754f,0.26549838f,-0.38778011f), new Quaternion(0.28332186f,0.19351572f,-0.05339987f,0.93777868f), new Quaternion(0.02540164f,0.50880295f,0.07199804f,0.85749088f)),
            new Pose(8, new Quaternion(-0.19680324f,0.86213020f,0.25346246f,-0.39211833f), new Quaternion(0.29453818f,0.17948255f,-0.05985265f,0.93672351f), new Quaternion(0.02619917f,0.49716047f,0.07368254f,0.86412728f)),
            new Pose(9, new Quaternion(-0.19037235f,0.88400159f,0.24233997f,-0.35152653f), new Quaternion(0.29960091f,0.17148886f,-0.06343766f,0.93637948f), new Quaternion(0.02917332f,0.48850345f,0.08013741f,0.86838430f)),
            new Pose(10, new Quaternion(-0.18182603f,0.91391471f,0.23866343f,-0.27338427f), new Quaternion(0.29626434f,0.17261872f,-0.06242409f,0.93730115f), new Quaternion(0.02660394f,0.48570921f,0.09292505f,0.86875988f)),
            new Pose(11, new Quaternion(-0.17912157f,0.93715388f,0.24702510f,-0.16922370f), new Quaternion(0.28220040f,0.18565593f,-0.05565237f,0.93957311f), new Quaternion(0.00900236f,0.49260991f,0.11535334f,0.86252423f)),
            new Pose(12, new Quaternion(-0.18215799f,0.94234760f,0.27530419f,-0.05483672f), new Quaternion(0.26223299f,0.20813737f,-0.04559536f,0.94118742f), new Quaternion(-0.02404863f,0.50777688f,0.14847744f,0.84825630f)),
            new Pose(13, new Quaternion(-0.18614048f,0.92480395f,0.32728936f,0.05450732f), new Quaternion(0.24261913f,0.22953606f,-0.03685342f,0.94185507f), new Quaternion(-0.06710923f,0.52182287f,0.18879177f,0.82918931f)),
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
            new Pose(25, new Quaternion(-0.24428561f,0.85710933f,0.43450903f,0.12996167f), new Quaternion(0.35696169f,0.18385869f,-0.06906591f,0.91323832f), new Quaternion(-0.13141722f,0.34467241f,0.16587287f,0.91455816f)),
            new Pose(26, new Quaternion(-0.26796483f,0.87471509f,0.40235864f,0.03429127f), new Quaternion(0.31069987f,0.17988127f,-0.06265036f,0.93122675f), new Quaternion(-0.13080104f,0.27273077f,0.13816560f,0.94309028f)),
            new Pose(27, new Quaternion(-0.29392922f,0.87928411f,0.36764775f,-0.07280254f), new Quaternion(0.28207134f,0.17741376f,-0.05819252f,0.94104928f), new Quaternion(-0.13157375f,0.19525304f,0.10834499f,0.96582916f)),
            new Pose(28, new Quaternion(-0.31365204f,0.86986155f,0.33508546f,-0.18077892f), new Quaternion(0.27783093f,0.17743753f,-0.05738396f,0.94235502f), new Quaternion(-0.13346375f,0.11650212f,0.07987226f,0.98093583f)),
            new Pose(29, new Quaternion(-0.32157127f,0.84944526f,0.30748508f,-0.28370335f), new Quaternion(0.29637957f,0.18112637f,-0.05965041f,0.93583878f), new Quaternion(-0.13345769f,0.04011003f,0.05551595f,0.98868509f)),
            new Pose(30, new Quaternion(-0.31699175f,0.82186977f,0.28457878f,-0.37823435f), new Quaternion(0.33040639f,0.18849442f,-0.06295223f,0.92268006f), new Quaternion(-0.12945775f,-0.03107898f,0.03592683f,0.99044639f)),
            new Pose(31, new Quaternion(-0.30374749f,0.79056157f,0.26327235f,-0.46199300f), new Quaternion(0.37036302f,0.19772878f,-0.06538474f,0.90523997f), new Quaternion(-0.12217321f,-0.09560615f,0.01943384f,0.98770213f)),
            new Pose(32, new Quaternion(-0.28681072f,0.75870670f,0.23963045f,-0.53355506f), new Quaternion(0.40766810f,0.20610638f,-0.06641696f,0.88708267f), new Quaternion(-0.11310122f,-0.15366118f,0.00372813f,0.98162236f)),
            new Pose(33, new Quaternion(-0.27023095f,0.72829767f,0.21221193f,-0.59289445f), new Quaternion(0.43798838f,0.21197788f,-0.06668007f,0.87108285f), new Quaternion(-0.10330334f,-0.20606774f,-0.01171153f,0.97299915f)),
            new Pose(34, new Quaternion(-0.25679043f,0.70066992f,0.17976134f,-0.64094165f), new Quaternion(0.45909644f,0.21512458f,-0.06680467f,0.85935383f), new Quaternion(-0.09377532f,-0.25428222f,-0.02636133f,0.96221194f)),
            new Pose(35, new Quaternion(-0.24556174f,0.67501440f,0.14564595f,-0.68032511f), new Quaternion(0.47440866f,0.21703185f,-0.06682765f,0.85051024f), new Quaternion(-0.08480343f,-0.29876302f,-0.03883251f,0.94975843f)),
            new Pose(36, new Quaternion(-0.23668402f,0.65114663f,0.11166320f,-0.71240443f), new Quaternion(0.48438715f,0.21840918f,-0.06664024f,0.84452685f), new Quaternion(-0.07702436f,-0.33913276f,-0.04834654f,0.93633265f)),
            new Pose(37, new Quaternion(-0.22989816f,0.62896902f,0.08107513f,-0.73822194f), new Quaternion(0.49121651f,0.21923654f,-0.06651832f,0.84036718f), new Quaternion(-0.07203720f,-0.37384413f,-0.05411324f,0.92310507f)),
            new Pose(38, new Quaternion(-0.22496881f,0.60925568f,0.05427983f,-0.75845253f), new Quaternion(0.49357363f,0.21929917f,-0.06659690f,0.83896233f), new Quaternion(-0.06944368f,-0.40372996f,-0.05736583f,0.91043334f)),
            new Pose(39, new Quaternion(-0.22404289f,0.59321877f,0.03102270f,-0.77261495f), new Quaternion(0.48852978f,0.21752765f,-0.06738057f,0.84230649f), new Quaternion(-0.07018048f,-0.42888900f,-0.05876023f,0.89870805f)),
            new Pose(40, new Quaternion(0.22444129f,-0.58261354f,-0.01234056f,0.78104756f), new Quaternion(0.47461107f,0.21219481f,-0.06956491f,0.85139792f), new Quaternion(-0.07346666f,-0.44888591f,-0.05747927f,0.88870705f)),
            new Pose(41, new Quaternion(0.23009135f,-0.57596529f,0.00473321f,0.78441032f), new Quaternion(0.44840131f,0.20346112f,-0.07208047f,0.86737780f), new Quaternion(-0.08003801f,-0.46543532f,-0.05548830f,0.87970730f)),
            new Pose(42, new Quaternion(0.23827092f,-0.57108784f,0.02106690f,0.78526545f), new Quaternion(0.41303667f,0.19176157f,-0.07385082f,0.88722842f), new Quaternion(-0.08974186f,-0.47899227f,-0.05286825f,0.87161790f)),
            new Pose(43, new Quaternion(0.24834839f,-0.56550728f,0.03764285f,0.78556197f), new Quaternion(0.37271065f,0.17771256f,-0.07418076f,0.90774569f), new Quaternion(-0.10370865f,-0.48888242f,-0.04856170f,0.86480071f)),
            new Pose(44, new Quaternion(0.25914497f,-0.55792760f,0.05560474f,0.78642786f), new Quaternion(0.33151372f,0.16237412f,-0.07284624f,0.92651321f), new Quaternion(-0.12151109f,-0.49541068f,-0.04263607f,0.85906081f)),
            new Pose(45, new Quaternion(0.26834905f,-0.54919692f,0.07523259f,0.78785252f), new Quaternion(0.29408426f,0.14612722f,-0.07068352f,0.94189443f), new Quaternion(-0.14285508f,-0.49874731f,-0.03526346f,0.85416628f)),
            new Pose(46, new Quaternion(0.27836251f,-0.54039689f,0.09858204f,0.78788774f), new Quaternion(0.26126975f,0.12897500f,-0.06822827f,0.95417423f), new Quaternion(-0.16936708f,-0.49894218f,-0.02791705f,0.84946579f)),
            new Pose(47, new Quaternion(0.28513288f,-0.53280875f,0.12116696f,0.78748501f), new Quaternion(0.23716548f,0.11419976f,-0.06606927f,0.96246860f), new Quaternion(-0.19549822f,-0.49601214f,-0.01963897f,0.84579354f)),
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
        // Turn the hips into the long diagonal. The elbow leads the grip out of the low pass.
        static readonly Pose[] crossTurn =
        {
            new Pose(0, new Quaternion(-0.08738805f,0.85879140f,0.44921331f,-0.23032164f), new Quaternion(0.42890518f,0.12376226f,-0.11037975f,0.88799750f), new Quaternion(-0.20972122f,0.50651105f,0.09937754f,0.83041416f)),
            new Pose(1, new Quaternion(-0.12439416f,0.87221263f,0.38591161f,-0.27357532f), new Quaternion(0.34862929f,0.06872818f,-0.11449803f,0.92769837f), new Quaternion(-0.13007479f,0.54890428f,0.15797255f,0.81045007f)),
            new Pose(2, new Quaternion(-0.16217414f,0.88824097f,0.37089877f,-0.21716729f), new Quaternion(0.30068723f,0.10440744f,-0.08709430f,0.94398139f), new Quaternion(0.02219153f,0.58131587f,0.21075605f,0.78559613f)),
            new Pose(3, new Quaternion(-0.15333670f,0.90081175f,0.39360513f,-0.10050400f), new Quaternion(0.26878192f,0.18388234f,-0.05430763f,0.94392492f), new Quaternion(0.18303081f,0.59207325f,0.18185734f,0.76346375f)),
            new Pose(4, new Quaternion(-0.06879358f,0.87445560f,0.47451040f,0.07372063f), new Quaternion(0.17864422f,0.28073945f,-0.01817990f,0.94283673f), new Quaternion(0.24864828f,0.66980345f,0.07489514f,0.69564940f)),
            new Pose(5, new Quaternion(0.02475193f,0.79949842f,0.57195629f,0.18181207f), new Quaternion(0.19610838f,0.28065921f,-0.01956880f,0.93935561f), new Quaternion(0.26061096f,0.75667830f,0.00709441f,0.59955779f)),
            new Pose(6, new Quaternion(0.15081515f,0.66559109f,0.67127775f,0.28918762f), new Quaternion(0.21233939f,0.28194344f,-0.02067038f,0.93541040f), new Quaternion(0.25865505f,0.84189146f,-0.03603306f,0.47224777f)),
            new Pose(7, new Quaternion(0.11012558f,0.60126987f,0.74681534f,0.26194227f), new Quaternion(0.21197767f,0.26306150f,-0.02494950f,0.94087281f), new Quaternion(0.24240405f,0.84193624f,-0.01042655f,0.48194910f)),
            new Pose(8, new Quaternion(-0.01224811f,0.57972812f,0.78405884f,0.22139790f), new Quaternion(0.20677834f,0.26219950f,-0.02459699f,0.94227869f), new Quaternion(0.23498436f,0.79184922f,0.04085913f,0.56221677f)),
            new Pose(9, new Quaternion(-0.14972381f,0.55876625f,0.79472938f,0.18376148f), new Quaternion(0.22981732f,0.26184039f,-0.02707785f,0.93695806f), new Quaternion(0.22037493f,0.71801572f,0.09981367f,0.65262972f)),
            new Pose(10, new Quaternion(-0.25860427f,0.52225461f,0.79605799f,0.16329614f), new Quaternion(0.28581201f,0.25778075f,-0.03369499f,0.92234767f), new Quaternion(0.18303344f,0.65598439f,0.15918929f,0.71473212f)),
            new Pose(11, new Quaternion(-0.31304203f,0.48386464f,0.79910529f,0.17120289f), new Quaternion(0.34874232f,0.25200188f,-0.04109189f,0.90176788f), new Quaternion(0.13570508f,0.62559222f,0.20094876f,0.74151069f)),
            new Pose(12, new Quaternion(-0.32052398f,0.44192318f,0.81484368f,0.19493090f), new Quaternion(0.40231003f,0.24609446f,-0.04739247f,0.88053286f), new Quaternion(0.08948615f,0.61820852f,0.22394761f,0.74810289f)),
            new Pose(13, new Quaternion(-0.29047218f,0.41211325f,0.83650788f,0.21457669f), new Quaternion(0.42913880f,0.24272557f,-0.05056140f,0.86854345f), new Quaternion(0.05189621f,0.60575135f,0.22977589f,0.75998364f)),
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

        // After impact let the point fall away, then lead back with the elbow.
        static readonly Pose[] finish =
        {
            new Pose(0, new Quaternion(0.112463f,-0.514723f,-0.000876f,0.849948f), new Quaternion(0.359455f,-0.117082f,-0.205221f,0.902756f), new Quaternion(-0.20301f,-0.121302f,0.088751f,0.967572f)),
            new Pose(1, new Quaternion(0.065167f,-0.668158f,-0.007734f,0.74112f), new Quaternion(0.358836f,-0.018919f,-0.156111f,0.920059f), new Quaternion(-0.190842f,-0.003083f,0.084738f,0.977952f)),
            new Pose(2, new Quaternion(-0.026976f,0.850572f,0.005559f,-0.525136f), new Quaternion(0.411878f,0.091842f,-0.121973f,0.898356f), new Quaternion(-0.184531f,0.127465f,0.060042f,0.972675f)),
            new Pose(3, new Quaternion(-0.033285f,0.936594f,0.051645f,-0.344987f), new Quaternion(0.515451f,0.156261f,-0.107144f,0.835711f), new Quaternion(-0.169268f,0.248371f,0.051194f,0.952386f)),
            new Pose(4, new Quaternion(-0.091282f,0.942138f,0.171731f,-0.273042f), new Quaternion(0.616147f,0.178921f,-0.098659f,0.760669f), new Quaternion(-0.13577f,0.362563f,0.073609f,0.919074f)),
            new Pose(5, new Quaternion(0.0420814f,0.9475341f,0.2928353f,-0.1210610f), new Quaternion(0.6768540f,0.1532466f,-0.1211619f,0.7097211f), new Quaternion(-0.0047819f,0.4197717f,0.0685487f,0.9050248f)),
            new Pose(6, new Quaternion(-0.0475898f,0.9480437f,0.3107634f,0.0487277f), new Quaternion(0.7266830f,0.1396074f,-0.1330865f,0.6593403f), new Quaternion(0.0490441f,0.4774568f,-0.0239305f,0.8769589f)),
            new Pose(7, new Quaternion(-0.1235358f,0.9466041f,0.2797366f,0.1021128f), new Quaternion(0.7365941f,0.1351472f,-0.1372939f,0.6483169f), new Quaternion(0.0472148f,0.4848119f,-0.0566016f,0.8715070f)),
            new Pose(8, new Quaternion(-0.1198253f,0.9606416f,0.2501409f,0.0154619f), new Quaternion(0.7371199f,0.1359419f,-0.1363626f,0.6477493f), new Quaternion(0.0011799f,0.4953308f,-0.0328762f,0.8680813f)),
            new Pose(9, new Quaternion(-0.1561643f,0.9426639f,0.2857905f,-0.0729470f), new Quaternion(0.7359753f,0.1447603f,-0.1266152f,0.6491174f), new Quaternion(-0.1031812f,0.5132786f,0.0036964f,0.8519889f)),
            new Pose(10, new Quaternion(-0.2166257f,0.9131809f,0.3341197f,-0.0868209f), new Quaternion(0.7005943f,0.1610246f,-0.1125431f,0.6859831f), new Quaternion(-0.1534973f,0.5260229f,0.0260346f,0.8360985f)),
            new Pose(11, new Quaternion(-0.2814129f,0.8737449f,0.3857353f,-0.0926555f), new Quaternion(0.6555944f,0.1754280f,-0.1011985f,0.7274475f), new Quaternion(-0.2052940f,0.5326237f,0.0499811f,0.8195537f)),
            new Pose(12, new Quaternion(-0.3316966f,0.8305964f,0.4461858f,0.0317056f), new Quaternion(0.5735270f,0.1995440f,-0.0822566f,0.7902422f), new Quaternion(-0.1950394f,0.5518674f,0.0459683f,0.8094992f)),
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
            new Pose(25, new Quaternion(-0.16436532f,0.78232235f,0.46108327f,0.38517269f), new Quaternion(0.35936207f,0.24178870f,-0.04602360f,0.90015496f), new Quaternion(-0.08309575f,0.53070492f,0.21057700f,0.81676478f)),
            new Pose(26, new Quaternion(-0.14965814f,0.80667524f,0.43173289f,0.37481223f), new Quaternion(0.31053891f,0.24551334f,-0.04006514f,0.91743314f), new Quaternion(-0.10668055f,0.53216711f,0.20449022f,0.81461719f)),
            new Pose(27, new Quaternion(-0.15025615f,0.81856969f,0.41070221f,0.37241165f), new Quaternion(0.25073000f,0.25393581f,-0.03130926f,0.93363312f), new Quaternion(-0.13806456f,0.53932359f,0.19615267f,0.80721272f)),
            new Pose(28, new Quaternion(-0.14522659f,0.82880300f,0.39376154f,0.37006308f), new Quaternion(0.20349926f,0.26086627f,-0.02453910f,0.94336349f), new Quaternion(-0.15836307f,0.54677901f,0.18379054f,0.80135815f)),
            new Pose(29, new Quaternion(-0.13975562f,0.83900691f,0.38357443f,0.35973105f), new Quaternion(0.17853837f,0.26475830f,-0.02103723f,0.94740938f), new Quaternion(-0.16908002f,0.55132215f,0.17402879f,0.79822917f)),
            new Pose(30, new Quaternion(-0.13709995f,0.84880955f,0.37968971f,0.34141129f), new Quaternion(0.17288434f,0.26506103f,-0.02036602f,0.94838752f), new Quaternion(-0.17469754f,0.55266187f,0.16842981f,0.79729357f)),
            new Pose(31, new Quaternion(-0.13684072f,0.85622285f,0.37897225f,0.32332195f), new Quaternion(0.17288696f,0.26505461f,-0.02036740f,0.94838880f), new Quaternion(-0.17712399f,0.55325069f,0.16588025f,0.79688425f)),
            new Pose(32, new Quaternion(-0.13896715f,0.86278274f,0.37656852f,0.30739262f), new Quaternion(0.17288384f,0.26506592f,-0.02036488f,0.94838626f), new Quaternion(-0.18072993f,0.55433320f,0.16203376f,0.79611334f)),
            new Pose(33, new Quaternion(-0.14339019f,0.86920445f,0.37120478f,0.29347894f), new Quaternion(0.17288249f,0.26506414f,-0.02036498f,0.94838701f), new Quaternion(-0.18742106f,0.55609725f,0.15415799f,0.79489906f)),
            new Pose(34, new Quaternion(-0.14491856f,0.87395533f,0.36750005f,0.28309785f), new Quaternion(0.17289369f,0.26503859f,-0.02037104f,0.94839197f), new Quaternion(-0.19031011f,0.55885157f,0.13710995f,0.79540420f)),
            new Pose(35, new Quaternion(-0.13959290f,0.87439726f,0.37438887f,0.27527483f), new Quaternion(0.17284060f,0.26251236f,-0.02083167f,0.94909401f), new Quaternion(-0.17712572f,0.56126831f,0.11574070f,0.80013027f)),
            new Pose(36, new Quaternion(-0.13339817f,0.86929478f,0.39614651f,0.26381708f), new Quaternion(0.17269629f,0.25787414f,-0.02167092f,0.95037219f), new Quaternion(-0.14327327f,0.55560655f,0.11007896f,0.81157671f)),
            new Pose(37, new Quaternion(-0.13463944f,0.86024613f,0.42638829f,0.24503436f), new Quaternion(0.17265177f,0.25522816f,-0.02215319f,0.95108316f), new Quaternion(-0.09716140f,0.53842813f,0.13156830f,0.82664659f)),
            new Pose(38, new Quaternion(-0.14196492f,0.85396089f,0.45004595f,0.21921542f), new Quaternion(0.18845967f,0.25656937f,-0.02375636f,0.94767650f), new Quaternion(-0.05966801f,0.51878540f,0.16106795f,0.83747153f)),
            new Pose(39, new Quaternion(-0.14900293f,0.85046813f,0.46920545f,0.18533302f), new Quaternion(0.23172487f,0.25844566f,-0.02812195f,0.93739991f), new Quaternion(-0.03684519f,0.50494648f,0.17924941f,0.84352898f)),
            new Pose(40, new Quaternion(-0.15195193f,0.84777410f,0.48697404f,0.14507231f), new Quaternion(0.29067788f,0.25540692f,-0.03487192f,0.92144323f), new Quaternion(-0.02114202f,0.49684591f,0.18265556f,0.84813566f)),
            new Pose(41, new Quaternion(-0.14985501f,0.84614141f,0.50080645f,0.10383204f), new Quaternion(0.34768106f,0.24532309f,-0.04360625f,0.90389875f), new Quaternion(-0.00814991f,0.49089650f,0.17701266f,0.85300687f)),
            new Pose(42, new Quaternion(-0.14282795f,0.84563688f,0.50985276f,0.06744336f), new Quaternion(0.39327258f,0.23081345f,-0.05365339f,0.88835981f), new Quaternion(0.00208179f,0.48493523f,0.16930872f,0.85800236f)),
            new Pose(43, new Quaternion(-0.14368834f,0.84498360f,0.51294811f,0.04733510f), new Quaternion(0.41861634f,0.22154801f,-0.06018706f,0.87866624f), new Quaternion(0.00188658f,0.48399994f,0.16654732f,0.85907071f)),
            new Pose(44, new Quaternion(-0.15459568f,0.84854278f,0.50387130f,0.04678718f), new Quaternion(0.42087382f,0.22078724f,-0.06075442f,0.87773978f), new Quaternion(-0.00908705f,0.48902483f,0.16697073f,0.85609165f)),
            new Pose(45, new Quaternion(-0.16155362f,0.85705234f,0.48619327f,0.05456939f), new Quaternion(0.40971920f,0.22258986f,-0.05889433f,0.88267513f), new Quaternion(-0.02108869f,0.49424408f,0.16480132f,0.85329865f)),
            new Pose(46, new Quaternion(-0.16459254f,0.86933695f,0.46119041f,0.06682785f), new Quaternion(0.38699787f,0.22560047f,-0.05538952f,0.89233910f), new Quaternion(-0.03340294f,0.49932810f,0.15968106f,0.85091577f)),
            new Pose(47, new Quaternion(-0.17019047f,0.88245147f,0.43050042f,0.08357026f), new Quaternion(0.35127376f,0.23065644f,-0.04968608f,0.90605499f), new Quaternion(-0.05054002f,0.50619003f,0.15463912f,0.84693807f)),
            new Pose(48, new Quaternion(-0.18009116f,0.89360866f,0.39817545f,0.10240633f), new Quaternion(0.30580497f,0.23643185f,-0.04265138f,0.92128397f), new Quaternion(-0.07519232f,0.51448520f,0.15192711f,0.84057674f)),
            new Pose(49, new Quaternion(-0.19220738f,0.90230500f,0.36716930f,0.11869589f), new Quaternion(0.26070065f,0.24053600f,-0.03615512f,0.93427534f), new Quaternion(-0.10509210f,0.52195485f,0.15174726f,0.83276140f)),
            new Pose(50, new Quaternion(-0.20261890f,0.90788369f,0.34570929f,0.12319855f), new Quaternion(0.23123591f,0.24254359f,-0.03204237f,0.94163467f), new Quaternion(-0.12952281f,0.52650898f,0.15161363f,0.82645353f)),
            new Pose(51, new Quaternion(-0.207527f,0.909309f,0.345223f,0.104453f), new Quaternion(0.231272f,0.243608f,-0.031781f,0.94136f), new Quaternion(-0.130904f,0.526588f,0.149462f,0.826578f)),
            new Pose(52, new Quaternion(-0.212542f,0.910545f,0.344337f,0.084653f), new Quaternion(0.231283f,0.243944f,-0.031698f,0.941273f), new Quaternion(-0.131626f,0.526628f,0.148337f,0.82664f)),
        };
        // Carry low past the foot and lift as the leg folds.
        static readonly Pose[] kick =
        {
            new Pose(0, new Quaternion(0.288467f,-0.545849f,-0.029972f,0.78609f), new Quaternion(0.238182f,0.070517f,-0.078108f,0.965503f), new Quaternion(-0.208697f,-0.299933f,0.06354f,0.928681f)),
            new Pose(1, new Quaternion(0.290183f,-0.522407f,0.137791f,0.789873f), new Quaternion(0.221062f,0.060847f,-0.075022f,0.970464f), new Quaternion(-0.219614f,-0.34356f,0.042997f,0.912079f)),
            new Pose(2, new Quaternion(0.274212f,-0.466502f,0.248046f,0.803528f), new Quaternion(0.220339f,0.051625f,-0.077119f,0.970999f), new Quaternion(-0.224145f,-0.383445f,0.039951f,0.89506f)),
            new Pose(3, new Quaternion(0.230993f,-0.38199f,0.320168f,0.835595f), new Quaternion(0.219535f,0.041641f,-0.07938f,0.971478f), new Quaternion(-0.229378f,-0.428041f,0.035766f,0.873434f)),
            new Pose(4, new Quaternion(0.183921f,-0.308211f,0.381499f,0.851844f), new Quaternion(0.219035f,0.035574f,-0.080749f,0.971719f), new Quaternion(-0.232316f,-0.471346f,0.02678f,0.850379f)),
            new Pose(5, new Quaternion(0.09160862f,-0.25271953f,0.46779821f,0.84196528f), new Quaternion(0.30422529f,-0.01476317f,-0.13470764f,0.94291191f), new Quaternion(-0.22756409f,-0.53097353f,-0.04184946f,0.81518729f)),
            new Pose(6, new Quaternion(0.01747859f,-0.20730210f,0.54050607f,0.81521379f), new Quaternion(0.37006665f,-0.04654243f,-0.17712460f,0.91077514f), new Quaternion(-0.21446247f,-0.57329504f,-0.10003067f,0.78443133f)),
            new Pose(7, new Quaternion(-0.03844919f,-0.15619775f,0.58951901f,0.79157518f), new Quaternion(0.39792819f,-0.08951574f,-0.21366521f,0.88768647f), new Quaternion(-0.20245040f,-0.60429651f,-0.13362612f,0.75893585f)),
            new Pose(8, new Quaternion(-0.08020233f,-0.09012782f,0.62352251f,0.77244045f), new Quaternion(0.39931713f,-0.14124020f,-0.24505536f,0.87209226f), new Quaternion(-0.19358193f,-0.62766347f,-0.14630174f,0.73970291f)),
            new Pose(9, new Quaternion(-0.10884736f,-0.01336798f,0.64618893f,0.75525719f), new Quaternion(0.38060597f,-0.19291315f,-0.26387306f,0.86504024f), new Quaternion(-0.19184347f,-0.64349903f,-0.14857890f,0.72596790f)),
            new Pose(10, new Quaternion(-0.13054961f,0.06300227f,0.65698129f,0.73983991f), new Quaternion(0.35445715f,-0.23032557f,-0.26672488f,0.86612245f), new Quaternion(-0.19293271f,-0.65494994f,-0.14721001f,0.71564430f)),
            new Pose(11, new Quaternion(-0.14781903f,0.13376132f,0.65635090f,0.72764067f), new Quaternion(0.32567815f,-0.24538825f,-0.25246906f,0.87748374f), new Quaternion(-0.19218838f,-0.66799600f,-0.14864339f,0.70338475f)),
            new Pose(12, new Quaternion(-0.16220392f,0.20017316f,0.65124511f,0.71379297f), new Quaternion(0.29967026f,-0.24905407f,-0.23331253f,0.89091811f), new Quaternion(-0.18556978f,-0.68665205f,-0.15659522f,0.68523774f)),
            new Pose(13, new Quaternion(-0.17707398f,0.25304468f,0.64940140f,0.69490361f), new Quaternion(0.28310554f,-0.25125331f,-0.22075030f,0.89888394f), new Quaternion(-0.17660624f,-0.70729591f,-0.16669813f,0.66389341f)),
            new Pose(14, new Quaternion(-0.18143198f,0.27875649f,0.65146461f,0.68188790f), new Quaternion(0.27639456f,-0.25214604f,-0.21556714f,0.90197519f), new Quaternion(-0.16958277f,-0.72406091f,-0.17407013f,0.64550529f)),
            new Pose(15, new Quaternion(-0.15899535f,0.26859676f,0.65568573f,0.68749727f), new Quaternion(0.27689404f,-0.25208146f,-0.21595659f,0.90174685f), new Quaternion(-0.16627281f,-0.73302766f,-0.17717067f,0.63532225f)),
            new Pose(16, new Quaternion(-0.10803764f,0.22467618f,0.66093857f,0.70781967f), new Quaternion(0.28051751f,-0.25161564f,-0.21878355f,0.90007403f), new Quaternion(-0.16606316f,-0.73573516f,-0.17735591f,0.63218800f)),
            new Pose(17, new Quaternion(-0.03199469f,0.15133544f,0.66431224f,0.73127503f), new Quaternion(0.28552579f,-0.25097650f,-0.22269955f,0.89771417f), new Quaternion(-0.16923309f,-0.73164627f,-0.17439952f,0.63689772f)),
            new Pose(18, new Quaternion(0.06186762f,0.05973882f,0.65788228f,0.74819421f), new Quaternion(0.28993813f,-0.25036784f,-0.22613080f,0.89560967f), new Quaternion(-0.17614551f,-0.71744577f,-0.16711660f,0.65292907f)),
            new Pose(19, new Quaternion(0.14972976f,-0.02705568f,0.64002837f,0.75313523f), new Quaternion(0.29154345f,-0.25013676f,-0.22734606f,0.89484512f), new Quaternion(-0.18584827f,-0.69281995f,-0.15605741f,0.67904861f)),
            new Pose(20, new Quaternion(0.20772544f,-0.08920617f,0.62166216f,0.74995238f), new Quaternion(0.29343373f,-0.24991519f,-0.22869381f,0.89394529f), new Quaternion(-0.19495246f,-0.66533288f,-0.14452598f,0.70600137f)),
            new Pose(21, new Quaternion(0.22533505f,-0.11983669f,0.61549917f,0.74567021f), new Quaternion(0.29984353f,-0.24903541f,-0.23334366f,0.89085687f), new Quaternion(-0.20079221f,-0.64560836f,-0.13632491f,0.72407725f)),
            new Pose(22, new Quaternion(0.21028526f,-0.13116721f,0.61922035f,0.74507813f), new Quaternion(0.31700891f,-0.23650578f,-0.24000485f,0.88654839f), new Quaternion(-0.20342017f,-0.63823317f,-0.13217658f,0.73062165f)),
            new Pose(23, new Quaternion(0.17907838f,-0.14124062f,0.61897817f,0.75156373f), new Quaternion(0.35399531f,-0.20287794f,-0.24887940f,0.87840020f), new Quaternion(-0.19602476f,-0.64056444f,-0.12570927f,0.73174358f)),
            new Pose(24, new Quaternion(0.14808664f,-0.15853691f,0.60867071f,0.76318829f), new Quaternion(0.40473509f,-0.15581596f,-0.25630537f,0.86383936f), new Quaternion(-0.17943034f,-0.64693288f,-0.11862384f,0.73158116f)),
            new Pose(25, new Quaternion(0.12903357f,-0.18245055f,0.58742578f,0.77781302f), new Quaternion(0.45291875f,-0.10922307f,-0.25701176f,0.84668760f), new Quaternion(-0.16373655f,-0.65124687f,-0.11548441f,0.73193662f)),
            new Pose(26, new Quaternion(0.12393517f,-0.20681418f,0.55391495f,0.79689786f), new Quaternion(0.48519323f,-0.06980135f,-0.24838400f,0.83547633f), new Quaternion(-0.15530027f,-0.65020784f,-0.11466536f,0.73482205f)),
            new Pose(27, new Quaternion(0.12533797f,-0.22549456f,0.49735603f,0.82829921f), new Quaternion(0.48951161f,-0.03208991f,-0.22323969f,0.84232575f), new Quaternion(-0.15317577f,-0.63905444f,-0.10936806f,0.74577827f)),
            new Pose(28, new Quaternion(0.13600678f,-0.23931442f,0.43210938f,0.85878534f), new Quaternion(0.46190301f,0.00297416f,-0.18790515f,0.86679203f), new Quaternion(-0.15870686f,-0.62253799f,-0.09903974f,0.75990112f)),
            new Pose(29, new Quaternion(0.16003611f,-0.25543126f,0.36471096f,0.88098197f), new Quaternion(0.40825199f,0.03633674f,-0.14876265f,0.89993312f), new Quaternion(-0.16884461f,-0.60223618f,-0.08621921f,0.77548006f)),
            new Pose(30, new Quaternion(0.19373483f,-0.28052475f,0.30175733f,0.89034555f), new Quaternion(0.34223912f,0.06880520f,-0.11188636f,0.93038684f), new Quaternion(-0.17985231f,-0.58107570f,-0.07774761f,0.78991106f)),
            new Pose(31, new Quaternion(0.23017941f,-0.31169362f,0.25538012f,0.88580219f), new Quaternion(0.28154846f,0.09878963f,-0.08287372f,0.95084332f), new Quaternion(-0.19157061f,-0.56660922f,-0.08194412f,0.79720754f)),
            new Pose(32, new Quaternion(0.26195469f,-0.34027692f,0.22748832f,0.87397964f), new Quaternion(0.23794096f,0.12513037f,-0.06337984f,0.96109806f), new Quaternion(-0.20081256f,-0.56420636f,-0.10060821f,0.79449575f)),
            new Pose(33, new Quaternion(0.28768128f,-0.36240516f,0.20754066f,0.86187520f), new Quaternion(0.21664825f,0.14445045f,-0.05326032f,0.96403368f), new Quaternion(-0.20456193f,-0.56958135f,-0.12119887f,0.78679243f)),
            new Pose(35, new Quaternion(0.32725129f,-0.39317785f,0.14005601f,0.84776299f), new Quaternion(0.23223987f,0.15993166f,-0.05299929f,0.95795489f), new Quaternion(-0.19014093f,-0.57450644f,-0.11685437f,0.78748577f)),
        };
        // Lead with the foot. The sword draws a slower counter arc on landing.
        static readonly Pose[] kickF =
        {
            new Pose(0, new Quaternion(0.140607f,-0.618572f,0.01724f,0.772853f), new Quaternion(0.209342f,-0.066686f,-0.103308f,0.970081f), new Quaternion(-0.192593f,-0.086755f,0.011956f,0.977363f)),
            new Pose(1, new Quaternion(0.02682f,0.798032f,0.013303f,-0.601871f), new Quaternion(0.300818f,0.036712f,-0.110157f,0.946586f), new Quaternion(-0.191281f,0.031575f,-0.01193f,0.980955f)),
            new Pose(2, new Quaternion(-0.007129f,0.889135f,0.135976f,-0.436919f), new Quaternion(0.347127f,0.139386f,-0.084944f,0.923503f), new Quaternion(-0.189153f,0.15455f,0.0255f,0.969374f)),
            new Pose(3, new Quaternion(-0.091397f,0.907836f,0.192257f,-0.361272f), new Quaternion(0.309903f,0.184537f,-0.060904f,0.930697f), new Quaternion(-0.178279f,0.253007f,0.071906f,0.948174f)),
            new Pose(4, new Quaternion(-0.140566f,0.9169f,0.23679f,-0.288904f), new Quaternion(0.27205f,0.212329f,-0.045874f,0.937444f), new Quaternion(-0.163135f,0.342923f,0.108409f,0.918716f)),
            new Pose(5, new Quaternion(-0.160856f,0.921376f,0.26655f,-0.232685f), new Quaternion(0.248051f,0.226431f,-0.038424f,0.941129f), new Quaternion(-0.148502f,0.41569f,0.132548f,0.887457f)),
            new Pose(6, new Quaternion(-0.17831112f,0.93037871f,0.25972364f,-0.18746796f), new Quaternion(0.21395969f,0.23548541f,-0.03150435f,0.94751008f), new Quaternion(-0.15442555f,0.46497789f,0.14358979f,0.85984317f)),
            new Pose(7, new Quaternion(-0.18475924f,0.93853914f,0.24238370f,-0.16204461f), new Quaternion(0.19523363f,0.24176957f,-0.02762649f,0.95008846f), new Quaternion(-0.16406745f,0.49333019f,0.14773464f,0.84135704f)),
            new Pose(8, new Quaternion(-0.19724420f,0.94480104f,0.21441161f,-0.14991125f), new Quaternion(0.18245036f,0.24853251f,-0.02461832f,0.95096656f), new Quaternion(-0.17821617f,0.50972706f,0.14938504f,0.82831240f)),
            new Pose(9, new Quaternion(-0.21428747f,0.94563397f,0.18846562f,-0.15600634f), new Quaternion(0.17442664f,0.25465138f,-0.02247262f,0.95090641f), new Quaternion(-0.19114990f,0.51654150f,0.14937390f,0.82117844f)),
            new Pose(10, new Quaternion(-0.22813906f,0.94170982f,0.15934226f,-0.18906407f), new Quaternion(0.17268806f,0.25584183f,-0.02204427f,0.95091421f), new Quaternion(-0.19660231f,0.51146170f,0.14234305f,0.82431361f)),
            new Pose(11, new Quaternion(-0.25056911f,0.92939041f,0.12825302f,-0.23874619f), new Quaternion(0.17257871f,0.25285429f,-0.02258193f,0.95172021f), new Quaternion(-0.20193630f,0.49872280f,0.13491255f,0.83204321f)),
            new Pose(12, new Quaternion(-0.28091469f,0.91350303f,0.11403728f,-0.27128334f), new Quaternion(0.17261619f,0.25634214f,-0.02194403f,0.95079483f), new Quaternion(-0.20698504f,0.49485884f,0.12743215f,0.83428590f)),
            new Pose(13, new Quaternion(-0.31244842f,0.90060557f,0.11939982f,-0.27754149f), new Quaternion(0.17276173f,0.26410794f,-0.02052830f,0.94867221f), new Quaternion(-0.21227443f,0.50546128f,0.11858332f,0.82788070f)),
            new Pose(14, new Quaternion(-0.33901498f,0.89046478f,0.12660848f,-0.27588334f), new Quaternion(0.17280804f,0.26512826f,-0.02034478f,0.94838309f), new Quaternion(-0.21646798f,0.51820271f,0.11056515f,0.81998958f)),
            new Pose(15, new Quaternion(-0.35473912f,0.88247628f,0.13481120f,-0.27788796f), new Quaternion(0.17275108f,0.26519193f,-0.02032749f,0.94837603f), new Quaternion(-0.21981658f,0.51769686f,0.10410439f,0.82026393f)),
            new Pose(16, new Quaternion(-0.35526325f,0.87903406f,0.15031043f,-0.28016766f), new Quaternion(0.17277335f,0.26510652f,-0.02034513f,0.94839547f), new Quaternion(-0.22220641f,0.51004544f,0.09859073f,0.82508050f)),
            new Pose(17, new Quaternion(-0.34731654f,0.87668538f,0.16440098f,-0.28942407f), new Quaternion(0.17274612f,0.26386192f,-0.02057229f,0.94874256f), new Quaternion(-0.22433521f,0.48955538f,0.09353147f,0.83741334f)),
            new Pose(18, new Quaternion(-0.34157512f,0.87733856f,0.17692500f,-0.28688155f), new Quaternion(0.17263842f,0.25959976f,-0.02134552f,0.94992016f), new Quaternion(-0.22548602f,0.47626780f,0.09070505f,0.84504298f)),
            new Pose(19, new Quaternion(-0.34023337f,0.88100917f,0.19060822f,-0.26782941f), new Quaternion(0.17254499f,0.25529281f,-0.02212848f,0.95108577f), new Quaternion(-0.22540477f,0.47675011f,0.09083140f,0.84477907f)),
            new Pose(20, new Quaternion(-0.34236401f,0.88568241f,0.20382811f,-0.23834358f), new Quaternion(0.17251748f,0.25325538f,-0.02250023f,0.95162659f), new Quaternion(-0.22409869f,0.48696765f,0.09386872f,0.83894633f)),
            new Pose(21, new Quaternion(-0.34716507f,0.89012725f,0.21441486f,-0.20291910f), new Quaternion(0.17258937f,0.25532893f,-0.02212675f,0.95106806f), new Quaternion(-0.22161905f,0.50262940f,0.09946660f,0.82967167f)),
            new Pose(22, new Quaternion(-0.35321739f,0.89336740f,0.22108804f,-0.16808401f), new Quaternion(0.17267779f,0.25914324f,-0.02143414f,0.95003565f), new Quaternion(-0.21721531f,0.52006748f,0.10872122f,0.81885714f)),
            new Pose(23, new Quaternion(-0.35840143f,0.89502166f,0.21896972f,-0.15012294f), new Quaternion(0.17265166f,0.25609942f,-0.02199219f,0.95085269f), new Quaternion(-0.20960446f,0.53170092f,0.12256642f,0.81138004f)),
            new Pose(24, new Quaternion(-0.35585034f,0.89624893f,0.21136106f,-0.15948322f), new Quaternion(0.18086760f,0.24254025f,-0.02558524f,0.95278882f), new Quaternion(-0.19417859f,0.53331381f,0.13907844f,0.81149753f)),
            new Pose(25, new Quaternion(-0.33417944f,0.89913425f,0.21378631f,-0.18487056f), new Quaternion(0.20732301f,0.22668773f,-0.03256715f,0.95108844f), new Quaternion(-0.16174025f,0.52986840f,0.15076389f,0.81874894f)),
            new Pose(26, new Quaternion(-0.29553917f,0.90187189f,0.22934320f,-0.21606801f), new Quaternion(0.25116314f,0.21272092f,-0.04259664f,0.94331989f), new Quaternion(-0.11694632f,0.52259449f,0.15792398f,0.82962556f)),
            new Pose(27, new Quaternion(-0.25210662f,0.90032236f,0.25336252f,-0.24833311f), new Quaternion(0.29767840f,0.20061150f,-0.05347305f,0.93181716f), new Quaternion(-0.07477769f,0.51128829f,0.16053344f,0.84096468f)),
            new Pose(28, new Quaternion(-0.21194641f,0.89255849f,0.28086350f,-0.28201729f), new Quaternion(0.33738753f,0.19045577f,-0.06334719f,0.91971919f), new Quaternion(-0.04418762f,0.49683947f,0.15966442f,0.85188337f)),
            new Pose(29, new Quaternion(-0.17859949f,0.88094391f,0.30447139f,-0.31517809f), new Quaternion(0.36619197f,0.18266465f,-0.07104210f,0.90966482f), new Quaternion(-0.02599810f,0.48051247f,0.15782101f,0.86227861f)),
            new Pose(30, new Quaternion(-0.15309721f,0.86915868f,0.31773808f,-0.34665103f), new Quaternion(0.38419755f,0.17787346f,-0.07598255f,0.90276239f), new Quaternion(-0.01956979f,0.46026296f,0.15603925f,0.87374297f)),
            new Pose(31, new Quaternion(-0.13404495f,0.85855113f,0.31983220f,-0.37766290f), new Quaternion(0.39579875f,0.17661108f,-0.07840064f,0.89777793f), new Quaternion(-0.02376903f,0.43248433f,0.15493942f,0.88791110f)),
            new Pose(32, new Quaternion(-0.11875581f,0.84892277f,0.31273766f,-0.40917276f), new Quaternion(0.40203843f,0.17706461f,-0.07917357f,0.89484343f), new Quaternion(-0.03420496f,0.39692436f,0.15458009f,0.90409406f)),
            new Pose(33, new Quaternion(-0.10555681f,0.83810085f,0.29939170f,-0.44363199f), new Quaternion(0.40408792f,0.17813355f,-0.07899429f,0.89372328f), new Quaternion(-0.04826805f,0.35284793f,0.15480805f,0.92152211f)),
            new Pose(34, new Quaternion(-0.09502751f,0.82194602f,0.28501572f,-0.48388073f), new Quaternion(0.40516629f,0.18045103f,-0.07807700f,0.89285032f), new Quaternion(-0.06633693f,0.29924623f,0.15657821f,0.93890062f)),
            new Pose(35, new Quaternion(-0.09135965f,0.79927075f,0.27038420f,-0.52887812f), new Quaternion(0.40584577f,0.18345068f,-0.07677610f,0.89204287f), new Quaternion(-0.09009201f,0.23814438f,0.16168816f,0.95342940f)),
            new Pose(36, new Quaternion(-0.09654960f,0.77316353f,0.24233307f,-0.57807526f), new Quaternion(0.38891457f,0.18270845f,-0.07458639f,0.89988886f), new Quaternion(-0.11422146f,0.16960073f,0.16082958f,0.96556869f)),
            new Pose(37, new Quaternion(-0.10833752f,0.74279536f,0.19273705f,-0.63195764f), new Quaternion(0.34054594f,0.17285671f,-0.07058129f,0.92150274f), new Quaternion(-0.12875656f,0.09325817f,0.14139377f,0.97710412f)),
            new Pose(38, new Quaternion(-0.13106105f,0.70554692f,0.14992625f,-0.68010931f), new Quaternion(0.30051453f,0.15989241f,-0.06749345f,0.93785397f), new Quaternion(-0.15097467f,0.02237254f,0.12450623f,0.98041028f)),
            new Pose(39, new Quaternion(-0.16010484f,0.66786594f,0.11060572f,-0.71839258f), new Quaternion(0.26307354f,0.14433978f,-0.06417818f,0.95175601f), new Quaternion(-0.17750835f,-0.04040300f,0.10535712f,0.97762890f)),
            new Pose(40, new Quaternion(0.18902793f,-0.63262460f,-0.07214958f,0.74756204f), new Quaternion(0.22449835f,0.12629348f,-0.05962015f,0.96441479f), new Quaternion(-0.20250567f,-0.09478263f,0.07972563f,0.97141728f)),
            new Pose(41, new Quaternion(0.21254884f,-0.59952722f,-0.03841164f,0.77065858f), new Quaternion(0.19276292f,0.10821887f,-0.05524275f,0.97369367f), new Quaternion(-0.22303849f,-0.14210770f,0.05059052f,0.96306793f)),
            new Pose(42, new Quaternion(0.22731320f,-0.57051592f,-0.00941807f,0.78914612f), new Quaternion(0.17283703f,0.09193822f,-0.05274194f,0.97923083f), new Quaternion(-0.23714488f,-0.18271803f,0.02168094f,0.95389012f)),
            new Pose(43, new Quaternion(0.23363890f,-0.54829335f,0.01065575f,0.80291576f), new Quaternion(0.16587212f,0.07984216f,-0.05288148f,0.98148623f), new Quaternion(-0.24256427f,-0.21538343f,-0.00148195f,0.94592302f)),
            new Pose(44, new Quaternion(0.23806925f,-0.53408476f,0.02196375f,0.81092176f), new Quaternion(0.16556916f,0.07478884f,-0.05372524f,0.98188955f), new Quaternion(-0.24200874f,-0.24206081f,-0.01731113f,0.93943529f)),
            new Pose(45, new Quaternion(0.24441097f,-0.52995522f,0.02701996f,0.81159144f), new Quaternion(0.16575563f,0.07774217f,-0.05323491f,0.98165537f), new Quaternion(-0.24023360f,-0.26288945f,-0.02434052f,0.93412231f)),
            new Pose(46, new Quaternion(0.24960243f,-0.53417766f,0.02606113f,0.80726308f), new Quaternion(0.16655740f,0.08534478f,-0.05207126f,0.98095030f), new Quaternion(-0.23510692f,-0.27787431f,-0.02490424f,0.93106948f)),
            new Pose(47, new Quaternion(0.25143024f,-0.54313905f,0.01909540f,0.80088587f), new Quaternion(0.17419899f,0.09529989f,-0.05249951f,0.97868097f), new Quaternion(-0.22786025f,-0.28946763f,-0.02158607f,0.92942038f)),
            new Pose(48, new Quaternion(0.24997369f,-0.55399883f,0.00672257f,0.79407384f), new Quaternion(0.19033473f,0.10659503f,-0.05490131f,0.97436956f), new Quaternion(-0.21893191f,-0.29871626f,-0.01500558f,0.92876921f)),
            new Pose(49, new Quaternion(0.24639405f,-0.56575543f,-0.00824915f,0.78685623f), new Quaternion(0.21065699f,0.11814769f,-0.05794276f,0.96866268f), new Quaternion(-0.20903804f,-0.30482316f,-0.00614994f,0.92916528f)),
            new Pose(50, new Quaternion(0.24405777f,-0.57853627f,-0.02094779f,0.77800564f), new Quaternion(0.22573167f,0.12798551f,-0.05951451f,0.96391024f), new Quaternion(-0.20105496f,-0.30769644f,0.00064100f,0.92999967f)),
            new Pose(51, new Quaternion(0.246989f,-0.5936f,-0.026865f,0.76545f), new Quaternion(0.226026f,0.132796f,-0.058387f,0.963259f), new Quaternion(-0.200704f,-0.308012f,-0.000499f,0.929971f)),
            new Pose(52, new Quaternion(0.249844f,-0.61209f,-0.036233f,0.749407f), new Quaternion(0.226448f,0.139857f,-0.056728f,0.96226f), new Quaternion(-0.200298f,-0.30445f,-0.000985f,0.93123f)),
        };
        // Keep a compact lift with the point rising after the foot.
        static readonly Pose[] kickU =
        {
            new Pose(0, new Quaternion(0.339294f,-0.455165f,-0.001403f,0.823227f), new Quaternion(0.235638f,0.15369f,-0.055352f,0.958014f), new Quaternion(-0.219337f,-0.473418f,0.009299f,0.853042f)),
            new Pose(1, new Quaternion(0.273195f,-0.383702f,0.159747f,0.867535f), new Quaternion(0.224516f,0.108982f,-0.063948f,0.966243f), new Quaternion(-0.219498f,-0.525492f,-0.010186f,0.821934f)),
            new Pose(2, new Quaternion(0.19586f,-0.318456f,0.261697f,0.889797f), new Quaternion(0.222676f,0.082417f,-0.070087f,0.968871f), new Quaternion(-0.217714f,-0.559409f,-0.021018f,0.799513f)),
            new Pose(3, new Quaternion(0.153518f,-0.26967f,0.298122f,0.902681f), new Quaternion(0.22237f,0.078212f,-0.071052f,0.969219f), new Quaternion(-0.220191f,-0.57124f,-0.020376f,0.790434f)),
            new Pose(6, new Quaternion(0.067511f,-0.164818f,0.364155f,0.914149f), new Quaternion(0.221421f,0.065521f,-0.073956f,0.97016f), new Quaternion(-0.223985f,-0.579618f,-0.017309f,0.783309f)),
            new Pose(7, new Quaternion(0.03531055f,-0.13048320f,0.37047502f,0.91895351f), new Quaternion(0.21005795f,0.03074717f,-0.07864315f,0.97403569f), new Quaternion(-0.23196052f,-0.57571552f,-0.03268134f,0.78337595f)),
            new Pose(8, new Quaternion(0.00295941f,-0.09500224f,0.36989650f,0.92419824f), new Quaternion(0.19640720f,-0.02101375f,-0.08566974f,0.97654663f), new Quaternion(-0.23528573f,-0.56928792f,-0.05897132f,0.78554075f)),
            new Pose(9, new Quaternion(-0.02722023f,-0.06344575f,0.36844056f,0.92708427f), new Quaternion(0.18827300f,-0.07359765f,-0.09449013f,0.97478627f), new Quaternion(-0.22837618f,-0.56434374f,-0.08227070f,0.78904499f)),
            new Pose(10, new Quaternion(-0.04498372f,-0.04624850f,0.37436445f,0.92503449f), new Quaternion(0.18308985f,-0.11229774f,-0.10118712f,0.97140542f), new Quaternion(-0.22501319f,-0.56030234f,-0.09081933f,0.79194836f)),
            new Pose(11, new Quaternion(-0.04572334f,-0.04361109f,0.39301574f,0.91735821f), new Quaternion(0.17598736f,-0.13367707f,-0.10234903f,0.96988843f), new Quaternion(-0.22469721f,-0.55741346f,-0.09176864f,0.79396468f)),
            new Pose(12, new Quaternion(-0.03624118f,-0.05906506f,0.42201665f,0.90393575f), new Quaternion(0.16732405f,-0.13443125f,-0.09742079f,0.97182308f), new Quaternion(-0.22615487f,-0.55388422f,-0.08725161f,0.79652583f)),
            new Pose(13, new Quaternion(-0.01990046f,-0.08202895f,0.46077383f,0.88349460f), new Quaternion(0.15850606f,-0.12200046f,-0.08953499f,0.97569217f), new Quaternion(-0.22689910f,-0.55249289f,-0.08598423f,0.79741778f)),
            new Pose(14, new Quaternion(0.01157408f,-0.11125537f,0.50136837f,0.85797321f), new Quaternion(0.15533532f,-0.09816699f,-0.08279034f,0.97947942f), new Quaternion(-0.22908207f,-0.55246287f,-0.07980848f,0.79745645f)),
            new Pose(15, new Quaternion(0.06682818f,-0.14039327f,0.53579027f,0.82991114f), new Quaternion(0.15598890f,-0.06931463f,-0.07733162f,0.98228446f), new Quaternion(-0.23004355f,-0.55110981f,-0.07692324f,0.79839887f)),
            new Pose(16, new Quaternion(0.14435708f,-0.16620376f,0.55817926f,0.79998329f), new Quaternion(0.15838184f,-0.03766804f,-0.07226448f,0.98400923f), new Quaternion(-0.22829228f,-0.54598671f,-0.08231742f,0.80187591f)),
            new Pose(17, new Quaternion(0.21947030f,-0.20082866f,0.56269231f,0.77128335f), new Quaternion(0.16129506f,0.00396819f,-0.06550357f,0.98472201f), new Quaternion(-0.22434788f,-0.53508487f,-0.09249021f,0.80919576f)),
            new Pose(18, new Quaternion(0.27404561f,-0.23836986f,0.55391320f,0.74917220f), new Quaternion(0.16437424f,0.05303643f,-0.05738954f,0.98329786f), new Quaternion(-0.21295321f,-0.52770580f,-0.11061372f,0.81482644f)),
            new Pose(19, new Quaternion(0.29188958f,-0.26923583f,0.55411519f,0.73162073f), new Quaternion(0.17173211f,0.09864726f,-0.05112639f,0.97885795f), new Quaternion(-0.19222211f,-0.53593842f,-0.14187274f,0.80974860f)),
            new Pose(20, new Quaternion(0.28393522f,-0.29204449f,0.56229299f,0.71966478f), new Quaternion(0.17664946f,0.13039476f,-0.04638335f,0.97449513f), new Quaternion(-0.16230800f,-0.54928429f,-0.17742367f,0.80028977f)),
            new Pose(21, new Quaternion(0.26691526f,-0.30177899f,0.57292744f,0.71375055f), new Quaternion(0.17216945f,0.14443593f,-0.04258918f,0.97348965f), new Quaternion(-0.13102182f,-0.56066764f,-0.20415406f,0.79171093f)),
            new Pose(22, new Quaternion(0.24514477f,-0.30079865f,0.58640731f,0.71102087f), new Quaternion(0.16882624f,0.14026295f,-0.04254575f,0.97468655f), new Quaternion(-0.11202658f,-0.57027345f,-0.21520677f,0.78480844f)),
            new Pose(23, new Quaternion(0.22657613f,-0.28959161f,0.60330730f,0.70768656f), new Quaternion(0.16796086f,0.12370960f,-0.04537136f,0.97694755f), new Quaternion(-0.11014651f,-0.57959343f,-0.21625814f,0.77792777f)),
            new Pose(24, new Quaternion(0.22111959f,-0.28437093f,0.60903950f,0.70661884f), new Quaternion(0.16710367f,0.10749219f,-0.04812688f,0.97887977f), new Quaternion(-0.11514588f,-0.57777073f,-0.21386005f,0.77922159f)),
            new Pose(25, new Quaternion(0.23420012f,-0.30492619f,0.58406612f,0.71486859f), new Quaternion(0.17767666f,0.09979266f,-0.05264687f,0.97759948f), new Quaternion(-0.11239724f,-0.55010795f,-0.21502713f,0.79906911f)),
            new Pose(26, new Quaternion(0.25323907f,-0.33420287f,0.54073099f,0.72923824f), new Quaternion(0.20638594f,0.09300813f,-0.06257737f,0.97202799f), new Quaternion(-0.12002139f,-0.50931093f,-0.20535116f,0.82705994f)),
            new Pose(27, new Quaternion(0.27185165f,-0.36672545f,0.50298909f,0.73390129f), new Quaternion(0.21293793f,0.08941477f,-0.06538952f,0.97076601f), new Quaternion(-0.14595966f,-0.45923993f,-0.19132435f,0.85509617f)),
            new Pose(28, new Quaternion(0.29254248f,-0.40599926f,0.46632022f,0.72947169f), new Quaternion(0.19329224f,0.09658168f,-0.05789540f,0.97465800f), new Quaternion(-0.17643205f,-0.39578528f,-0.16653526f,0.88571539f)),
            new Pose(29, new Quaternion(0.30709122f,-0.46740198f,0.42316408f,0.71285520f), new Quaternion(0.17498478f,0.11903650f,-0.04813587f,0.97616268f), new Quaternion(-0.20282431f,-0.31253595f,-0.13311867f,0.91840242f)),
            new Pose(30, new Quaternion(0.31722572f,-0.54568362f,0.37281930f,0.68014925f), new Quaternion(0.16923946f,0.15255311f,-0.04038603f,0.97285894f), new Quaternion(-0.22449854f,-0.21452664f,-0.09250426f,0.94605586f)),
            new Pose(31, new Quaternion(0.32433605f,-0.62962318f,0.31445772f,0.63205784f), new Quaternion(0.17069128f,0.18886082f,-0.03403428f,0.96645628f), new Quaternion(-0.23548276f,-0.11243559f,-0.05859870f,0.96357268f)),
            new Pose(32, new Quaternion(-0.33515757f,0.69518414f,-0.26061832f,-0.58005733f), new Quaternion(0.17144794f,0.21541197f,-0.02929986f,0.96090832f), new Quaternion(-0.24141400f,-0.03104261f,-0.02643991f,0.96956514f)),
            new Pose(33, new Quaternion(-0.34232026f,0.73571464f,-0.21375365f,-0.54392113f), new Quaternion(0.17181280f,0.22408044f,-0.02776716f,0.95890422f), new Quaternion(-0.24262612f,0.01280522f,-0.00495187f,0.97002272f)),
            new Pose(34, new Quaternion(-0.34702851f,0.74782957f,-0.18085683f,-0.53629559f), new Quaternion(0.17130899f,0.21284061f,-0.02977588f,0.96149129f), new Quaternion(-0.24287556f,0.01232800f,0.00691184f,0.96995449f)),
            new Pose(35, new Quaternion(-0.34806246f,0.73334277f,-0.16541529f,-0.56008811f), new Quaternion(0.17057551f,0.18551796f,-0.03462463f,0.96710300f), new Quaternion(-0.24247097f,-0.02727683f,0.00870824f,0.96973603f)),
            new Pose(36, new Quaternion(-0.35037843f,0.69211290f,-0.17667992f,-0.60580434f), new Quaternion(0.17907183f,0.15399727f,-0.04239522f,0.97078358f), new Quaternion(-0.24252647f,-0.10071483f,0.00659850f,0.96488025f)),
            new Pose(37, new Quaternion(-0.32987867f,0.63591738f,-0.20580695f,-0.66665782f), new Quaternion(0.21340215f,0.12312564f,-0.05750307f,0.96746731f), new Quaternion(-0.24089928f,-0.19482655f,0.00122295f,0.95079370f)),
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
        // Sweep outside the bent knee and rise in front. Never turn the grip through the spine.
        static readonly Pose[] kickD =
        {
            new Pose(0, new Quaternion(-0.17507314f,0.83366929f,0.49319154f,0.17637179f), new Quaternion(0.45000031f,0.18227542f,-0.08343040f,0.87023834f), new Quaternion(-0.09185433f,0.66101297f,0.13653122f,0.73210918f)),
            new Pose(1, new Quaternion(-0.22686721f,0.75728660f,0.52593934f,0.31374526f), new Quaternion(0.49653994f,0.14998947f,-0.10829656f,0.84807022f), new Quaternion(-0.13401825f,0.76730675f,0.06501065f,0.62374119f)),
            new Pose(2, new Quaternion(-0.24874381f,0.64584903f,0.58948760f,0.41654521f), new Quaternion(0.54654598f,0.14701443f,-0.11737362f,0.81602554f), new Quaternion(-0.20226118f,0.83790659f,-0.00844809f,0.50688421f)),
            new Pose(3, new Quaternion(-0.22822529f,0.53320455f,0.60099045f,0.54992418f), new Quaternion(0.46853151f,0.18117619f,-0.08634163f,0.86034792f), new Quaternion(-0.24247010f,0.88940527f,0.00761534f,0.38743841f)),
            new Pose(4, new Quaternion(-0.11965354f,0.46518484f,0.64347788f,0.59600529f), new Quaternion(0.51196860f,0.16273268f,-0.10261032f,0.83718418f), new Quaternion(-0.19065065f,0.91473470f,-0.05378829f,0.35216413f)),
            new Pose(5, new Quaternion(-0.07717254f,0.47177592f,0.64355882f,0.59774905f), new Quaternion(0.43862137f,0.13318956f,-0.10731645f,0.88224431f), new Quaternion(-0.05806456f,0.91225596f,0.02507295f,0.40470843f)),
            new Pose(6, new Quaternion(-0.12180269f,0.51464911f,0.67673419f,0.51218282f), new Quaternion(0.49377851f,0.04405821f,-0.17359049f,0.85094536f), new Quaternion(0.08584382f,0.87197201f,0.05445461f,0.47888449f)),
            new Pose(7, new Quaternion(-0.21864578f,0.50152414f,0.71623246f,0.43321891f), new Quaternion(0.57910442f,0.01592104f,-0.22426381f,0.78363916f), new Quaternion(0.17373821f,0.82286394f,0.11030389f,0.52966312f)),
            new Pose(8, new Quaternion(-0.33449699f,0.49139664f,0.68062425f,0.42824261f), new Quaternion(0.62224953f,0.04354010f,-0.21448473f,0.75160234f), new Quaternion(0.16440221f,0.81386951f,0.15500611f,0.53531434f)),
            new Pose(9, new Quaternion(-0.41857912f,0.49198595f,0.62052471f,0.44462392f), new Quaternion(0.62873580f,0.07669203f,-0.18629263f,0.75106902f), new Quaternion(0.11161707f,0.82244206f,0.18708215f,0.52548164f)),
            new Pose(10, new Quaternion(-0.45329337f,0.48266689f,0.59319598f,0.45790428f), new Quaternion(0.62337336f,0.09724716f,-0.16727176f,0.75760728f), new Quaternion(0.07160363f,0.82789314f,0.20269471f,0.51805474f)),
            new Pose(11, new Quaternion(-0.45324851f,0.46681756f,0.60147883f,0.46354113f), new Quaternion(0.61940120f,0.10525579f,-0.15977924f,0.76140263f), new Quaternion(0.05817016f,0.82737771f,0.20647099f,0.51906848f)),
            new Pose(12, new Quaternion(-0.44314049f,0.45409124f,0.61838046f,0.46371679f), new Quaternion(0.61705483f,0.10931362f,-0.15599415f,0.76351798f), new Quaternion(0.05863004f,0.82398403f,0.21024744f,0.52288512f)),
            new Pose(13, new Quaternion(-0.43651262f,0.44595144f,0.63634909f,0.45347975f), new Quaternion(0.63452128f,0.10996869f,-0.15793805f,0.74856209f), new Quaternion(0.06788294f,0.81852832f,0.21241133f,0.52941922f)),
            new Pose(14, new Quaternion(-0.42949128f,0.44463841f,0.64222894f,0.45318420f), new Quaternion(0.62923831f,0.11637576f,-0.15167633f,0.75333267f), new Quaternion(0.06410682f,0.81709745f,0.21630878f,0.53052105f)),
            new Pose(15, new Quaternion(-0.42388929f,0.44376486f,0.64636316f,0.45343719f), new Quaternion(0.61608863f,0.12441452f,-0.14325383f,0.76448294f), new Quaternion(0.04933293f,0.81962076f,0.21543064f,0.52856192f)),
            new Pose(16, new Quaternion(-0.41045986f,0.45388724f,0.63999681f,0.46466457f), new Quaternion(0.58192607f,0.13313241f,-0.13203336f,0.79133116f), new Quaternion(0.02062407f,0.82595366f,0.20448070f,0.52494080f)),
            new Pose(17, new Quaternion(-0.39119944f,0.47614880f,0.62087695f,0.48451742f), new Quaternion(0.52766462f,0.14180287f,-0.11822102f,0.82914763f), new Quaternion(-0.01547828f,0.83409444f,0.18771701f,0.51846815f)),
            new Pose(18, new Quaternion(-0.37701371f,0.50085445f,0.60002612f,0.49696493f), new Quaternion(0.47100967f,0.15041122f,-0.10392890f,0.86297459f), new Quaternion(-0.05020114f,0.83980815f,0.17450095f,0.51161659f)),
            new Pose(19, new Quaternion(-0.36794865f,0.53152076f,0.57572123f,0.50064413f), new Quaternion(0.41736925f,0.15891270f,-0.09027041f,0.89016904f), new Quaternion(-0.08005834f,0.84044384f,0.16531151f,0.50982047f)),
            new Pose(20, new Quaternion(-0.36268930f,0.56920875f,0.54868185f,0.49336204f), new Quaternion(0.37398912f,0.16524478f,-0.07964197f,0.90911135f), new Quaternion(-0.10050449f,0.83597459f,0.15602840f,0.51643052f)),
            new Pose(21, new Quaternion(-0.36444677f,0.60628030f,0.52568975f,0.47249660f), new Quaternion(0.34881722f,0.16848941f,-0.07366191f,0.91897322f), new Quaternion(-0.10935573f,0.82867872f,0.14656074f,0.52901120f)),
            new Pose(22, new Quaternion(-0.36739093f,0.64355163f,0.50423480f,0.44341005f), new Quaternion(0.33435794f,0.16724473f,-0.07138548f,0.92473676f), new Quaternion(-0.10912290f,0.82049132f,0.13385837f,0.54494781f)),
            new Pose(23, new Quaternion(-0.36995077f,0.67793500f,0.48517172f,0.41005971f), new Quaternion(0.32986255f,0.16159803f,-0.07268546f,0.92725056f), new Quaternion(-0.10156354f,0.81293137f,0.11741810f,0.56128462f)),
            new Pose(24, new Quaternion(-0.36999807f,0.70886977f,0.46786203f,0.37644416f), new Quaternion(0.33068238f,0.15293632f,-0.07615888f,0.92814841f), new Quaternion(-0.09106098f,0.80564003f,0.09861162f,0.57699895f)),
            new Pose(25, new Quaternion(-0.36848939f,0.73480169f,0.45328871f,0.34469029f), new Quaternion(0.33475791f,0.14391741f,-0.08046537f,0.92776627f), new Quaternion(-0.08160574f,0.79778889f,0.08166393f,0.59178069f)),
            new Pose(26, new Quaternion(-0.36549173f,0.75580352f,0.44202142f,0.31590172f), new Quaternion(0.33975019f,0.13679200f,-0.08430783f,0.92668762f), new Quaternion(-0.07553303f,0.78893209f,0.06969491f,0.60582468f)),
            new Pose(27, new Quaternion(-0.36120857f,0.77246978f,0.43375096f,0.29099642f), new Quaternion(0.34405886f,0.13312432f,-0.08672268f,0.92540834f), new Quaternion(-0.07321882f,0.77932904f,0.06378990f,0.61904451f)),
            new Pose(28, new Quaternion(-0.35531754f,0.78572173f,0.42845852f,0.26984088f), new Quaternion(0.34630426f,0.13345166f,-0.08710943f,0.92448687f), new Quaternion(-0.07357802f,0.76951613f,0.06260197f,0.63127823f)),
            new Pose(29, new Quaternion(-0.34859093f,0.79594956f,0.42597365f,0.25198236f), new Quaternion(0.34544927f,0.13795011f,-0.08513813f,0.92433006f), new Quaternion(-0.07591213f,0.76015359f,0.06462905f,0.64204903f)),
            new Pose(30, new Quaternion(-0.34153328f,0.80401761f,0.42551336f,0.23632410f), new Quaternion(0.34167873f,0.14605008f,-0.08114365f,0.92484633f), new Quaternion(-0.08000834f,0.75113091f,0.06843500f,0.65170367f)),
            new Pose(31, new Quaternion(-0.33566548f,0.81058710f,0.42512958f,0.22258050f), new Quaternion(0.33661552f,0.15727877f,-0.07577819f,0.92531673f), new Quaternion(-0.08685842f,0.74191377f,0.07394097f,0.66072105f)),
            new Pose(32, new Quaternion(-0.33270911f,0.81549643f,0.42455345f,0.20982037f), new Quaternion(0.33399434f,0.17140839f,-0.06993611f,0.92421636f), new Quaternion(-0.09776615f,0.73167908f,0.08252815f,0.66953462f)),
            new Pose(33, new Quaternion(-0.33316312f,0.81893926f,0.42334182f,0.19779414f), new Quaternion(0.33664995f,0.18802758f,-0.06414484f,0.92043353f), new Quaternion(-0.11372979f,0.71972846f,0.09468515f,0.67830022f)),
            new Pose(34, new Quaternion(-0.33616070f,0.82110026f,0.42162313f,0.18714774f), new Quaternion(0.34387090f,0.20628465f,-0.05827329f,0.91422299f), new Quaternion(-0.13475258f,0.70662695f,0.10915353f,0.68600700f)),
            new Pose(35, new Quaternion(-0.34051642f,0.82208149f,0.41977799f,0.17893300f), new Quaternion(0.35463697f,0.22433469f,-0.05254906f,0.90617060f), new Quaternion(-0.15836540f,0.69429845f,0.12356005f,0.69108825f)),
            new Pose(36, new Quaternion(-0.34413019f,0.82238357f,0.41830347f,0.17401689f), new Quaternion(0.36742922f,0.23899284f,-0.04787049f,0.89754477f), new Quaternion(-0.17939885f,0.68564988f,0.13540079f,0.69236328f)),
            new Pose(37, new Quaternion(-0.34362067f,0.82310691f,0.41836036f,0.17144809f), new Quaternion(0.38046958f,0.24671749f,-0.04564577f,0.89010664f), new Quaternion(-0.19135533f,0.68213428f,0.14339670f,0.69102341f)),
            new Pose(38, new Quaternion(-0.33584763f,0.82560758f,0.42223374f,0.16521849f), new Quaternion(0.39228136f,0.24729166f,-0.04620654f,0.88477518f), new Quaternion(-0.19168743f,0.67821819f,0.14875306f,0.69364872f)),
            new Pose(39, new Quaternion(-0.31913010f,0.83170355f,0.43112131f,0.14338618f), new Quaternion(0.39908183f,0.24647970f,-0.04701278f,0.88191340f), new Quaternion(-0.18649164f,0.65834614f,0.15521384f,0.71253764f)),
            new Pose(40, new Quaternion(-0.29137458f,0.84100786f,0.44498002f,0.09899197f), new Quaternion(0.39476149f,0.24699418f,-0.04650210f,0.88373910f), new Quaternion(-0.17681375f,0.61275995f,0.16619785f,0.75209070f)),
            new Pose(41, new Quaternion(-0.25926586f,0.85051448f,0.45542509f,0.04465792f), new Quaternion(0.37337492f,0.24954901f,-0.04393048f,0.89240494f), new Quaternion(-0.16103528f,0.55151113f,0.18167524f,0.79805841f)),
            new Pose(42, new Quaternion(-0.23835962f,0.86341199f,0.44393870f,0.02495715f), new Quaternion(0.33834297f,0.24738531f,-0.04200014f,0.90695123f), new Quaternion(-0.13963212f,0.52418452f,0.19839753f,0.81631604f)),
            new Pose(43, new Quaternion(-0.22321603f,0.88816800f,0.40086597f,0.02527198f), new Quaternion(0.28590856f,0.23808999f,-0.03984685f,0.92735197f), new Quaternion(-0.12985715f,0.51933949f,0.18706808f,0.82366811f)),
            new Pose(44, new Quaternion(-0.20997109f,0.91272383f,0.34904425f,0.03186624f), new Quaternion(0.23066243f,0.22647466f,-0.03597634f,0.94562666f), new Quaternion(-0.13188794f,0.52171072f,0.14868644f,0.82964802f)),
            new Pose(45, new Quaternion(-0.21131f,0.911904f,0.349752f,0.038126f), new Quaternion(0.230379f,0.219333f,-0.037715f,0.94731f), new Quaternion(-0.131445f,0.519214f,0.149749f,0.831092f)),
        };
        // Keep the guard on the outside of the support leg. Dip under the
        // free sleeve as the hips pass, then let the elbow open through the
        // heel strike. Unwind the hilt above the belt as the foot lands.
        // The point sinks as the hips turn and rises toward the guard as the leg lands.
        static readonly Pose[] kickB =
        {
            new Pose(0, new Quaternion(-0.14833472f,0.84743513f,0.50680004f,0.05481083f), new Quaternion(0.40494996f,0.23037916f,-0.05482626f,0.88313932f), new Quaternion(-0.09078927f,0.60592457f,0.12152149f,0.78092589f)),
            new Pose(1, new Quaternion(-0.10163868f,0.79936808f,0.57043003f,0.15902775f), new Quaternion(0.37541034f,0.26117785f,-0.03909382f,0.88843957f), new Quaternion(-0.08914644f,0.69042429f,0.06582642f,0.71486648f)),
            new Pose(2, new Quaternion(-0.04481246f,0.78645742f,0.58410409f,0.19570126f), new Quaternion(0.45238330f,0.24753910f,-0.04904819f,0.85537595f), new Quaternion(-0.14414789f,0.73991469f,0.00602122f,0.65704747f)),
            new Pose(3, new Quaternion(-0.02096372f,0.78763538f,0.57807135f,0.21218990f), new Quaternion(0.51669727f,0.22479007f,-0.06404623f,0.82364521f), new Quaternion(-0.16162284f,0.78641823f,-0.02669782f,0.59557674f)),
            new Pose(4, new Quaternion(-0.06352489f,0.79275684f,0.55703685f,0.23918847f), new Quaternion(0.44347448f,0.24701441f,-0.04904746f,0.86017941f), new Quaternion(-0.15974934f,0.82684867f,0.01181833f,0.53913056f)),
            new Pose(5, new Quaternion(-0.05735633f,0.81592580f,0.57005749f,0.07752291f), new Quaternion(0.33284276f,0.22118185f,-0.05121489f,0.91524386f), new Quaternion(-0.14187632f,0.77737875f,0.07191200f,0.60859022f)),
            new Pose(6, new Quaternion(-0.12637198f,0.81805420f,0.55895277f,-0.04887999f), new Quaternion(0.25949340f,0.20473340f,-0.04612892f,0.94266618f), new Quaternion(-0.16107647f,0.71958578f,0.15428312f,0.65760732f)),
            new Pose(7, new Quaternion(-0.14129370f,0.80744288f,0.55208625f,-0.15255445f), new Quaternion(0.21118420f,0.17602431f,-0.04468697f,0.96042686f), new Quaternion(-0.16105775f,0.65946679f,0.17834485f,0.71229002f)),
            new Pose(8, new Quaternion(-0.16498684f,0.80028139f,0.53545750f,-0.21357505f), new Quaternion(0.18154568f,0.15577757f,-0.04261497f,0.97003014f), new Quaternion(-0.16523156f,0.60921856f,0.17769263f,0.75496795f)),
            new Pose(9, new Quaternion(-0.18980581f,0.80222399f,0.50853045f,-0.24861055f), new Quaternion(0.17300898f,0.14610962f,-0.04247657f,0.97309589f), new Quaternion(-0.16900761f,0.56664249f,0.17417142f,0.78741160f)),
            new Pose(10, new Quaternion(-0.20065739f,0.80183882f,0.49333586f,-0.27094436f), new Quaternion(0.18125675f,0.14434507f,-0.04480371f,0.97175260f), new Quaternion(-0.17367649f,0.52954567f,0.16948599f,0.81282985f)),
            new Pose(11, new Quaternion(-0.20224530f,0.80212308f,0.48857244f,-0.27747499f), new Quaternion(0.19384635f,0.15217550f,-0.04618037f,0.96805660f), new Quaternion(-0.18043016f,0.49775604f,0.16221869f,0.83268780f)),
            new Pose(12, new Quaternion(-0.20105025f,0.80588969f,0.48912824f,-0.26622204f), new Quaternion(0.19984227f,0.16829501f,-0.04405976f,0.96426064f), new Quaternion(-0.18861947f,0.47239066f,0.15285733f,0.84729239f)),
            new Pose(13, new Quaternion(-0.19468347f,0.80896233f,0.49408137f,-0.25211485f), new Quaternion(0.20250830f,0.18544630f,-0.04086176f,0.96069265f), new Quaternion(-0.19481296f,0.44962929f,0.14469393f,0.85961915f)),
            new Pose(14, new Quaternion(-0.19116166f,0.81541107f,0.49671065f,-0.22768519f), new Quaternion(0.19372366f,0.20550984f,-0.03497478f,0.95865198f), new Quaternion(-0.20041873f,0.43436060f,0.13700192f,0.86740629f)),
            new Pose(15, new Quaternion(-0.18636833f,0.82179486f,0.49917591f,-0.20185011f), new Quaternion(0.18370203f,0.22573623f,-0.02926421f,0.95626373f), new Quaternion(-0.20446210f,0.42533876f,0.13087538f,0.87186801f)),
            new Pose(16, new Quaternion(-0.18023284f,0.82672054f,0.50295733f,-0.17630428f), new Quaternion(0.17629512f,0.24427273f,-0.02465175f,0.95322776f), new Quaternion(-0.20920251f,0.42311783f,0.12317354f,0.87294553f)),
            new Pose(17, new Quaternion(-0.17341728f,0.82888443f,0.50959552f,-0.15228082f), new Quaternion(0.17274851f,0.25821365f,-0.02161399f,0.95027180f), new Quaternion(-0.21672215f,0.42748359f,0.10944014f,0.87081120f)),
            new Pose(18, new Quaternion(-0.16757910f,0.82713368f,0.51933247f,-0.13439089f), new Quaternion(0.17279310f,0.26504062f,-0.02035951f,0.94840999f), new Quaternion(-0.22485635f,0.43433171f,0.09202799f,0.86736753f)),
            new Pose(19, new Quaternion(-0.16666928f,0.82149310f,0.52991973f,-0.12866826f), new Quaternion(0.17274159f,0.26509813f,-0.02034338f,0.94840364f), new Quaternion(-0.22916226f,0.43584574f,0.08108794f,0.86657250f)),
            new Pose(20, new Quaternion(-0.16803685f,0.81323327f,0.54205018f,-0.12882881f), new Quaternion(0.17271159f,0.26508775f,-0.02034211f,0.94841204f), new Quaternion(-0.23112069f,0.43380013f,0.07543703f,0.86758857f)),
            new Pose(21, new Quaternion(-0.17070145f,0.80420379f,0.55304456f,-0.13512585f), new Quaternion(0.17267660f,0.26506701f,-0.02034222f,0.94842420f), new Quaternion(-0.23221396f,0.43101267f,0.07211613f,0.86896721f)),
            new Pose(22, new Quaternion(-0.17199815f,0.79679615f,0.56124827f,-0.14329306f), new Quaternion(0.17261156f,0.26520630f,-0.02030928f,0.94839781f), new Quaternion(-0.23239181f,0.43461827f,0.07219077f,0.86711562f)),
            new Pose(23, new Quaternion(-0.16001851f,0.79434195f,0.57158550f,-0.12924767f), new Quaternion(0.17267194f,0.26504455f,-0.02034568f,0.94843125f), new Quaternion(-0.22993338f,0.46988659f,0.07912453f,0.84857324f)),
            new Pose(24, new Quaternion(-0.15197373f,0.79269599f,0.57645173f,-0.12743805f), new Quaternion(0.17240891f,0.25391955f,-0.02231588f,0.95147361f), new Quaternion(-0.22647121f,0.50462136f,0.08856260f,0.82838683f)),
            new Pose(25, new Quaternion(-0.15039113f,0.78725215f,0.58227967f,-0.13626058f), new Quaternion(0.17219334f,0.23972592f,-0.02475911f,0.95512718f), new Quaternion(-0.22232484f,0.52590186f,0.09795957f,0.81510909f)),
            new Pose(26, new Quaternion(-0.16722818f,0.77598644f,0.58533891f,-0.16510040f), new Quaternion(0.17187011f,0.22272884f,-0.02762523f,0.95921289f), new Quaternion(-0.21619074f,0.52385403f,0.10998694f,0.81654234f)),
            new Pose(27, new Quaternion(-0.18456900f,0.76120857f,0.58863339f,-0.20001633f), new Quaternion(0.17167320f,0.21452756f,-0.02885173f,0.96107950f), new Quaternion(-0.18797957f,0.50954788f,0.12472172f,0.83034278f)),
            new Pose(28, new Quaternion(-0.19160036f,0.74739729f,0.59446769f,-0.22648347f), new Quaternion(0.17181215f,0.21806496f,-0.02797680f,0.96028410f), new Quaternion(-0.14187863f,0.49644187f,0.13871788f,0.84508773f)),
            new Pose(29, new Quaternion(-0.18472164f,0.73989846f,0.60264560f,-0.23504567f), new Quaternion(0.17211191f,0.22752173f,-0.02607630f,0.95808735f), new Quaternion(-0.09025567f,0.49666063f,0.14867060f,0.85034063f)),
            new Pose(30, new Quaternion(-0.16906194f,0.73713829f,0.61318293f,-0.22814882f), new Quaternion(0.17243383f,0.23903695f,-0.02386543f,0.95527920f), new Quaternion(-0.04696233f,0.50603650f,0.15067212f,0.84795018f)),
            new Pose(31, new Quaternion(-0.15518926f,0.73485606f,0.62598781f,-0.20986217f), new Quaternion(0.17264684f,0.24822875f,-0.02215279f,0.95293484f), new Quaternion(-0.02497548f,0.52095642f,0.14367521f,0.84103393f)),
            new Pose(32, new Quaternion(-0.15129235f,0.73157106f,0.63856414f,-0.18479785f), new Quaternion(0.17273988f,0.25290186f,-0.02135282f,0.95170670f), new Quaternion(-0.02572980f,0.53789208f,0.13207762f,0.83220526f)),
            new Pose(33, new Quaternion(-0.15897786f,0.72832970f,0.64784723f,-0.15670306f), new Quaternion(0.17274460f,0.25494198f,-0.02111737f,0.95116662f), new Quaternion(-0.04201396f,0.55316829f,0.12005845f,0.82330167f)),
            new Pose(34, new Quaternion(-0.17257760f,0.72938424f,0.65003455f,-0.12518259f), new Quaternion(0.17281134f,0.25909682f,-0.02056851f,0.95004316f), new Quaternion(-0.06034666f,0.56468292f,0.11123685f,0.81554758f)),
            new Pose(35, new Quaternion(-0.18408329f,0.73692235f,0.64359188f,-0.09406532f), new Quaternion(0.17290440f,0.26402186f,-0.01991685f,0.94868322f), new Quaternion(-0.07163129f,0.57072940f,0.10409805f,0.81135720f)),
            new Pose(36, new Quaternion(-0.18972309f,0.74890169f,0.63120121f,-0.06882173f), new Quaternion(0.17292510f,0.26505852f,-0.01997387f,0.94838913f), new Quaternion(-0.07579546f,0.57233591f,0.09540356f,0.81091603f)),
            new Pose(37, new Quaternion(-0.18908657f,0.76312060f,0.61587709f,-0.05087869f), new Quaternion(0.17284261f,0.26420068f,-0.02033169f,0.94863589f), new Quaternion(-0.07675300f,0.56862582f,0.08372324f,0.81471717f)),
            new Pose(38, new Quaternion(-0.17736851f,0.78237900f,0.59546668f,-0.04292958f), new Quaternion(0.17364800f,0.26104267f,-0.02114503f,0.94934503f), new Quaternion(-0.06382087f,0.56068277f,0.07498196f,0.82215536f)),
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

        // The sweep now starts in the same grip as the standing cut. Preserve
        // a preceding high guard briefly, then follow each key on its own tick.
        internal static Pose PivotGrip(MoveId move, Pose from, int age, int joinAge)
        {
            float weight = Mathf.Clamp01(Quaternion.Angle(from.arm, relaxed.arm) / 58f);
            float fade = Mathf.SmoothStep(1f, 0f, (age + 1f) / (joinAge + 1f));
            Pose key = move == MoveId.KickBack ? kickB[age] : kickD[age];
            return key.Blend(from, weight * fade);
        }

        // Lead and follow are ticks around the existing damaging window.
        // Width is the fraction of steel used for the wake, measured from the tip.
        internal static (int lead, int follow, float width, float life) Stroke(MoveId move) => move switch
        {
            MoveId.Jab           => (4, 0, .39f, .115f),
            MoveId.Cross         => (5, 0, .48f, .125f),
            MoveId.Finisher      => (7, 1, .62f, .170f),
            MoveId.Heavy         => (6, 0, .65f, .180f),
            MoveId.WeaponForward => (4, 0, .36f, .120f),
            MoveId.WeaponUp      => (3, 3, .54f, .155f),
            MoveId.WeaponDown    => (6, 0, .56f, .145f),
            MoveId.WeaponBack    => (5, 1, .44f, .135f),
            _                    => (3, 5, .00f, .120f)
        };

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
