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

        static readonly Pose[] ready =
        {
            new Pose(0, new Quaternion(-0.141959f,0.865781f,0.479018f,0.028504f), new Quaternion(0.429494f,0.233293f,-0.055274f,0.870663f), new Quaternion(-0.103433f,0.524357f,0.192086f,0.823076f)),
        };
        static readonly Pose[] guard =
        {
            new Pose(0, new Quaternion(-0.335649f,0.807496f,0.16373f,-0.456599f), new Quaternion(0.42652f,0.149368f,-0.096688f,0.886804f), new Quaternion(-0.088798f,0.27391f,-0.02017f,0.957435f)),
        };
        static readonly Pose[] jab =
        {
            new Pose(0, new Quaternion(-0.03068f,-0.491904f,0.137525f,0.859172f), new Quaternion(0.343061f,-0.108375f,-0.190951f,0.913292f), new Quaternion(-0.198685f,-0.151332f,0.036459f,0.967623f)),
            new Pose(3, new Quaternion(-0.061348f,0.897422f,0.17211f,-0.401557f), new Quaternion(0.525636f,0.169223f,-0.100064f,0.827682f), new Quaternion(-0.162192f,0.238069f,0.136388f,0.947848f)),
            new Pose(6, new Quaternion(-0.268256f,0.905347f,0.29255f,-0.150996f), new Quaternion(0.472491f,0.224045f,-0.062777f,0.850068f), new Quaternion(-0.094825f,0.489937f,0.202981f,0.842477f)),
            new Pose(7, new Quaternion(-0.288762f,0.901388f,0.318535f,-0.051504f), new Quaternion(0.444575f,0.231362f,-0.057215f,0.863453f), new Quaternion(-0.085093f,0.521646f,0.213268f,0.821682f)),
            new Pose(8, new Quaternion(-0.293454f,0.894287f,0.336944f,0.024573f), new Quaternion(0.419412f,0.234539f,-0.053976f,0.875312f), new Quaternion(-0.082604f,0.521738f,0.224198f,0.818964f)),
            new Pose(9, new Quaternion(-0.262235f,0.900291f,0.337909f,0.080785f), new Quaternion(0.410802f,0.235575f,-0.052868f,0.879176f), new Quaternion(-0.082099f,0.521664f,0.224975f,0.818848f)),
            new Pose(10, new Quaternion(-0.168891f,0.933227f,0.300228f,0.102111f), new Quaternion(0.42453f,0.227198f,-0.057928f,0.874528f), new Quaternion(-0.093945f,0.520857f,0.207378f,0.822725f)),
            new Pose(11, new Quaternion(-0.114988f,0.943717f,0.280275f,0.132751f), new Quaternion(0.445808f,0.220616f,-0.062884f,0.865234f), new Quaternion(-0.101266f,0.517842f,0.196951f,0.826314f)),
            new Pose(12, new Quaternion(-0.128122f,0.920562f,0.307355f,0.204166f), new Quaternion(0.475789f,0.227094f,-0.061232f,0.847528f), new Quaternion(-0.096553f,0.52358f,0.202713f,0.821857f)),
            new Pose(13, new Quaternion(-0.137732f,0.894752f,0.328314f,0.269553f), new Quaternion(0.503468f,0.222994f,-0.064794f,0.832223f), new Quaternion(-0.093272f,0.523179f,0.207773f,0.821227f)),
            new Pose(15, new Quaternion(-0.134216f,0.866166f,0.332195f,0.348409f), new Quaternion(0.518089f,0.220701f,-0.066676f,0.823668f), new Quaternion(-0.094715f,0.523358f,0.205549f,0.821508f)),
            new Pose(18, new Quaternion(-0.156119f,0.863499f,0.315283f,0.361378f), new Quaternion(0.425316f,0.233814f,-0.054736f,0.872606f), new Quaternion(-0.098419f,0.5238f,0.199833f,0.822201f)),
            new Pose(21, new Quaternion(-0.178333f,0.87027f,0.28804f,0.357574f), new Quaternion(0.301337f,0.245053f,-0.039289f,0.920653f), new Quaternion(-0.101908f,0.524193f,0.194443f,0.822818f)),
            new Pose(24, new Quaternion(-0.189981f,0.880573f,0.272875f,0.337694f), new Quaternion(0.236279f,0.238652f,-0.033657f,0.941321f), new Quaternion(-0.105588f,0.524583f,0.188753f,0.82343f)),
            new Pose(27, new Quaternion(-0.198439f,0.887733f,0.285217f,0.301999f), new Quaternion(0.231095f,0.238468f,-0.033043f,0.942675f), new Quaternion(-0.113597f,0.525345f,0.176352f,0.824626f)),
            new Pose(30, new Quaternion(-0.204577f,0.900109f,0.302674f,0.237363f), new Quaternion(0.231008f,0.236002f,-0.033647f,0.943295f), new Quaternion(-0.122124f,0.526027f,0.163118f,0.825696f)),
            new Pose(33, new Quaternion(-0.210698f,0.909915f,0.32532f,0.147746f), new Quaternion(0.231034f,0.23673f,-0.033468f,0.943113f), new Quaternion(-0.126871f,0.526348f,0.155739f,0.826201f)),
            new Pose(35, new Quaternion(-0.214441f,0.909801f,0.343908f,0.089464f), new Quaternion(0.231315f,0.24489f,-0.031466f,0.941027f), new Quaternion(-0.12655f,0.526327f,0.156238f,0.826168f)),
        };
        static readonly Pose[] heavy =
        {
            new Pose(0, new Quaternion(-0.036368f,-0.414519f,0.22474f,0.881103f), new Quaternion(0.381742f,-0.159131f,-0.244292f,0.877081f), new Quaternion(-0.195999f,-0.259173f,-0.00648f,0.945712f)),
            new Pose(3, new Quaternion(0.164567f,0.813736f,0.311666f,-0.462187f), new Quaternion(0.707354f,0.14276f,-0.130768f,0.679831f), new Quaternion(-0.181972f,0.14818f,0.071904f,0.969412f)),
            new Pose(6, new Quaternion(-0.110916f,0.835886f,0.395581f,-0.364017f), new Quaternion(0.707802f,0.1773f,-0.095204f,0.677139f), new Quaternion(-0.136308f,0.462558f,0.149302f,0.863232f)),
            new Pose(9, new Quaternion(-0.282444f,0.870253f,0.296493f,-0.273817f), new Quaternion(0.708975f,0.180994f,-0.091242f,0.675478f), new Quaternion(-0.148114f,0.527831f,0.114005f,0.828529f)),
            new Pose(12, new Quaternion(-0.309521f,0.880992f,0.223353f,-0.279577f), new Quaternion(0.713456f,0.179791f,-0.091818f,0.670988f), new Quaternion(-0.174923f,0.527246f,0.080475f,0.82761f)),
            new Pose(15, new Quaternion(-0.300363f,0.874795f,0.239465f,-0.295249f), new Quaternion(0.702621f,0.182673f,-0.090424f,0.681746f), new Quaternion(-0.181774f,0.527019f,0.069707f,0.827254f)),
            new Pose(18, new Quaternion(-0.24086f,0.88762f,0.313344f,-0.236501f), new Quaternion(0.656463f,0.194014f,-0.084484f,0.72407f), new Quaternion(-0.153259f,0.527373f,0.114546f,0.82781f)),
            new Pose(19, new Quaternion(-0.20106f,0.895756f,0.351513f,-0.183399f), new Quaternion(0.630797f,0.199728f,-0.081181f,0.745395f), new Quaternion(-0.13444f,0.526774f,0.143951f,0.826869f)),
            new Pose(20, new Quaternion(-0.156685f,0.899411f,0.390956f,-0.116889f), new Quaternion(0.604188f,0.205254f,-0.077756f,0.766017f), new Quaternion(-0.115821f,0.525536f,0.172903f,0.824926f)),
            new Pose(21, new Quaternion(-0.120244f,0.895487f,0.425819f,-0.048191f), new Quaternion(0.584437f,0.209112f,-0.075214f,0.780416f), new Quaternion(-0.102285f,0.524234f,0.19386f,0.822882f)),
            new Pose(22, new Quaternion(-0.100393f,0.885945f,0.452496f,0.016446f), new Quaternion(0.576332f,0.210638f,-0.074171f,0.786112f), new Quaternion(-0.096043f,0.523519f,0.2035f,0.821761f)),
            new Pose(23, new Quaternion(-0.091275f,0.873588f,0.471427f,0.07918f), new Quaternion(0.580149f,0.209923f,-0.074662f,0.783444f), new Quaternion(-0.094481f,0.52333f,0.205909f,0.821463f)),
            new Pose(24, new Quaternion(-0.089771f,0.860169f,0.481086f,0.143554f), new Quaternion(0.5894f,0.208161f,-0.075853f,0.776867f), new Quaternion(-0.095013f,0.523395f,0.205089f,0.821565f)),
            new Pose(25, new Quaternion(-0.089612f,0.84732f,0.482007f,0.204175f), new Quaternion(0.597791f,0.206525f,-0.076933f,0.770762f), new Quaternion(-0.096451f,0.523568f,0.20287f,0.821838f)),
            new Pose(27, new Quaternion(-0.08943f,0.831643f,0.471082f,0.280097f), new Quaternion(0.591593f,0.207737f,-0.076135f,0.775285f), new Quaternion(-0.098952f,0.523861f,0.19901f,0.822297f)),
            new Pose(30, new Quaternion(-0.111083f,0.841825f,0.436509f,0.297407f), new Quaternion(0.5021f,0.223203f,-0.064618f,0.833007f), new Quaternion(-0.100085f,0.52399f,0.19726f,0.8225f)),
            new Pose(33, new Quaternion(-0.138553f,0.855412f,0.393066f,0.307527f), new Quaternion(0.369283f,0.24021f,-0.047525f,0.896477f), new Quaternion(-0.101768f,0.524177f,0.194659f,0.822794f)),
            new Pose(36, new Quaternion(-0.152689f,0.857326f,0.368509f,0.325392f), new Quaternion(0.273287f,0.2488f,-0.035171f,0.928534f), new Quaternion(-0.102209f,0.524225f,0.193978f,0.822869f)),
            new Pose(39, new Quaternion(-0.156801f,0.868115f,0.34098f,0.324841f), new Quaternion(0.233096f,0.250401f,-0.030293f,0.939174f), new Quaternion(-0.102906f,0.524301f,0.1929f,0.822987f)),
            new Pose(42, new Quaternion(-0.159025f,0.875963f,0.33247f,0.311229f), new Quaternion(0.231314f,0.244854f,-0.031475f,0.941037f), new Quaternion(-0.103123f,0.524324f,0.192565f,0.823024f)),
            new Pose(45, new Quaternion(-0.160742f,0.874711f,0.338564f,0.307274f), new Quaternion(0.231487f,0.250145f,-0.030173f,0.939644f), new Quaternion(-0.103318f,0.524345f,0.192264f,0.823057f)),
            new Pose(48, new Quaternion(-0.163192f,0.877368f,0.341369f,0.29506f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.105796f,0.524604f,0.188431f,0.823463f)),
            new Pose(51, new Quaternion(-0.167835f,0.884197f,0.338835f,0.274259f), new Quaternion(0.231517f,0.251062f,-0.029947f,0.939399f), new Quaternion(-0.110716f,0.525084f,0.180816f,0.824217f)),
            new Pose(54, new Quaternion(-0.174371f,0.892695f,0.336969f,0.243192f), new Quaternion(0.231361f,0.246285f,-0.031123f,0.940663f), new Quaternion(-0.116336f,0.525579f,0.172103f,0.824993f)),
            new Pose(57, new Quaternion(-0.182255f,0.90118f,0.336976f,0.202742f), new Quaternion(0.231128f,0.239411f,-0.032811f,0.942436f), new Quaternion(-0.122255f,0.526036f,0.162915f,0.825711f)),
            new Pose(60, new Quaternion(-0.19199f,0.907898f,0.338748f,0.155278f), new Quaternion(0.230925f,0.233704f,-0.034209f,0.943867f), new Quaternion(-0.127539f,0.52639f,0.154699f,0.826266f)),
            new Pose(63, new Quaternion(-0.203967f,0.91049f,0.343497f,0.106838f), new Quaternion(0.230944f,0.234232f,-0.03408f,0.943737f), new Quaternion(-0.130262f,0.526552f,0.15046f,0.826521f)),
            new Pose(65, new Quaternion(-0.212128f,0.909936f,0.34741f,0.079533f), new Quaternion(0.231103f,0.238699f,-0.032986f,0.942617f), new Quaternion(-0.130513f,0.526566f,0.15007f,0.826543f)),
        };
        static readonly Pose[] up =
        {
            new Pose(0, new Quaternion(-0.119202f,0.903971f,0.385161f,-0.142406f), new Quaternion(0.361192f,0.151839f,-0.082887f,0.916305f), new Quaternion(-0.122486f,0.446827f,0.17822f,0.86809f)),
            new Pose(3, new Quaternion(0.018684f,0.917115f,0.308904f,-0.251256f), new Quaternion(0.452487f,0.177064f,-0.086529f,0.869722f), new Quaternion(-0.113424f,0.48341f,0.185588f,0.847943f)),
            new Pose(6, new Quaternion(0.038196f,0.917912f,0.309446f,-0.245401f), new Quaternion(0.55429f,0.214629f,-0.071335f,0.801005f), new Quaternion(-0.09503f,0.523397f,0.205063f,0.821568f)),
            new Pose(9, new Quaternion(0.026905f,0.924711f,0.231449f,-0.301027f), new Quaternion(0.683979f,0.187429f,-0.088025f,0.699496f), new Quaternion(-0.080494f,0.521427f,0.227442f,0.818477f)),
            new Pose(12, new Quaternion(-0.120132f,0.954827f,0.144536f,-0.230179f), new Quaternion(0.713456f,0.179791f,-0.091818f,0.670988f), new Quaternion(-0.076001f,0.520943f,0.232772f,0.817716f)),
            new Pose(13, new Quaternion(-0.17757f,0.95768f,0.152362f,-0.16764f), new Quaternion(0.713456f,0.179791f,-0.091818f,0.670988f), new Quaternion(-0.076728f,0.520853f,0.233225f,0.817576f)),
            new Pose(14, new Quaternion(-0.225373f,0.953054f,0.175478f,-0.100513f), new Quaternion(0.713456f,0.179791f,-0.091818f,0.670988f), new Quaternion(-0.076728f,0.520853f,0.233225f,0.817576f)),
            new Pose(15, new Quaternion(-0.265305f,0.940613f,0.208614f,-0.036618f), new Quaternion(0.713456f,0.179791f,-0.091818f,0.670988f), new Quaternion(-0.076206f,0.520918f,0.232899f,0.817677f)),
            new Pose(16, new Quaternion(-0.299016f,0.920509f,0.250149f,0.026045f), new Quaternion(0.713456f,0.179791f,-0.091818f,0.670988f), new Quaternion(-0.071811f,0.521449f,0.230161f,0.818511f)),
            new Pose(17, new Quaternion(-0.340422f,0.888318f,0.297271f,0.081448f), new Quaternion(0.713456f,0.179791f,-0.091818f,0.670988f), new Quaternion(-0.067753f,0.521926f,0.227631f,0.81926f)),
            new Pose(18, new Quaternion(-0.380609f,0.847447f,0.346437f,0.1302f), new Quaternion(0.713456f,0.179791f,-0.091818f,0.670988f), new Quaternion(-0.062809f,0.52249f,0.224547f,0.820145f)),
            new Pose(21, new Quaternion(-0.434044f,0.74014f,0.488723f,0.157954f), new Quaternion(0.713118f,0.177358f,-0.094404f,0.671636f), new Quaternion(-0.051776f,0.52368f,0.217656f,0.822013f)),
            new Pose(24, new Quaternion(-0.432968f,0.709622f,0.55355f,0.05058f), new Quaternion(0.657434f,0.164267f,-0.111196f,0.726934f), new Quaternion(-0.090652f,0.5236f,0.202845f,0.822484f)),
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
            new Pose(0, new Quaternion(-0.217485f,0.696119f,0.051858f,-0.682224f), new Quaternion(0.212494f,-0.036081f,-0.096659f,0.9717f), new Quaternion(-0.188457f,0.017384f,0.11215f,0.975502f)),
            new Pose(3, new Quaternion(-0.054238f,0.908324f,0.168017f,-0.379177f), new Quaternion(0.3196f,0.205756f,-0.055035f,0.923305f), new Quaternion(-0.152f,0.365564f,0.124354f,0.909832f)),
            new Pose(6, new Quaternion(-0.15754f,0.923552f,0.13843f,-0.321044f), new Quaternion(0.264655f,0.249435f,-0.03406f,0.930903f), new Quaternion(-0.112695f,0.522448f,0.178299f,0.82617f)),
            new Pose(9, new Quaternion(-0.156226f,0.91877f,0.110294f,-0.345384f), new Quaternion(0.258056f,0.249905f,-0.033211f,0.932658f), new Quaternion(-0.099802f,0.523958f,0.197697f,0.82245f)),
            new Pose(12, new Quaternion(-0.086666f,0.945375f,0.161664f,-0.269479f), new Quaternion(0.389508f,0.238025f,-0.050128f,0.888322f), new Quaternion(-0.090464f,0.52282f,0.212101f,0.820663f)),
            new Pose(13, new Quaternion(-0.07002f,0.956463f,0.201078f,-0.199606f), new Quaternion(0.459661f,0.229345f,-0.059156f,0.855928f), new Quaternion(-0.087251f,0.522391f,0.21705f,0.81999f)),
            new Pose(14, new Quaternion(-0.064769f,0.958237f,0.254113f,-0.114081f), new Quaternion(0.52844f,0.219024f,-0.068008f,0.817407f), new Quaternion(-0.078556f,0.522212f,0.22181f,0.819709f)),
            new Pose(15, new Quaternion(-0.072074f,0.946708f,0.312622f,-0.028592f), new Quaternion(0.575712f,0.210753f,-0.074091f,0.786543f), new Quaternion(-0.074716f,0.521587f,0.228141f,0.818728f)),
            new Pose(16, new Quaternion(-0.09859f,0.921099f,0.3745f,0.040084f), new Quaternion(0.607647f,0.204557f,-0.078201f,0.763418f), new Quaternion(-0.076728f,0.520853f,0.233225f,0.817576f)),
            new Pose(17, new Quaternion(-0.120754f,0.888071f,0.43056f,0.106617f), new Quaternion(0.643005f,0.197059f,-0.082752f,0.735435f), new Quaternion(-0.076728f,0.520853f,0.233225f,0.817576f)),
            new Pose(18, new Quaternion(-0.15024f,0.84856f,0.478276f,0.16919f), new Quaternion(0.667432f,0.191448f,-0.085895f,0.714495f), new Quaternion(-0.076728f,0.520853f,0.233225f,0.817576f)),
            new Pose(19, new Quaternion(-0.175144f,0.810804f,0.511634f,0.223947f), new Quaternion(0.679807f,0.18846f,-0.087488f,0.703342f), new Quaternion(-0.076728f,0.520853f,0.233225f,0.817576f)),
            new Pose(21, new Quaternion(-0.200439f,0.755231f,0.555609f,0.284163f), new Quaternion(0.661494f,0.192847f,-0.085131f,0.719714f), new Quaternion(-0.078608f,0.521308f,0.229043f,0.81829f)),
            new Pose(24, new Quaternion(-0.210904f,0.759618f,0.556091f,0.263177f), new Quaternion(0.505581f,0.210304f,-0.072621f,0.833598f), new Quaternion(-0.095736f,0.508971f,0.207856f,0.829806f)),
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
            new Pose(0, new Quaternion(0.198582f,-0.445392f,0.051022f,0.871543f), new Quaternion(0.389908f,0.067405f,-0.127403f,0.909503f), new Quaternion(-0.183769f,-0.463478f,-0.060972f,0.864696f)),
            new Pose(3, new Quaternion(-0.129435f,-0.635014f,-0.102076f,0.754708f), new Quaternion(0.630252f,0.079193f,-0.18437f,0.750012f), new Quaternion(-0.172802f,-0.3912f,-0.075721f,0.90076f)),
            new Pose(6, new Quaternion(-0.127012f,0.729672f,0.10496f,-0.663649f), new Quaternion(0.476583f,0.108135f,-0.129393f,0.862805f), new Quaternion(-0.180379f,-0.331218f,-0.062261f,0.924057f)),
            new Pose(9, new Quaternion(-0.271878f,0.743431f,0.078882f,-0.605946f), new Quaternion(0.300818f,0.133833f,-0.076343f,0.941153f), new Quaternion(-0.159746f,-0.290399f,-0.128325f,0.93471f)),
            new Pose(11, new Quaternion(-0.318984f,0.703892f,0.116955f,-0.623785f), new Quaternion(0.238749f,0.145706f,-0.058149f,0.958325f), new Quaternion(-0.151127f,-0.253458f,-0.170503f,0.940132f)),
            new Pose(12, new Quaternion(-0.324705f,0.671863f,0.1546f,-0.647508f), new Quaternion(0.229071f,0.151527f,-0.05442f,0.960002f), new Quaternion(-0.150221f,-0.23622f,-0.182835f,0.942446f)),
            new Pose(13, new Quaternion(0.313816f,-0.634187f,-0.187597f,0.681274f), new Quaternion(0.227163f,0.152299f,-0.053792f,0.960369f), new Quaternion(-0.149318f,-0.227578f,-0.191462f,0.943003f)),
            new Pose(14, new Quaternion(0.289656f,-0.597323f,-0.202453f,0.719942f), new Quaternion(0.227043f,0.150168f,-0.054296f,0.960704f), new Quaternion(-0.149395f,-0.221869f,-0.194838f,0.94366f)),
            new Pose(15, new Quaternion(0.253931f,-0.558869f,-0.19061f,0.766063f), new Quaternion(0.228015f,0.145816f,-0.05561f,0.961069f), new Quaternion(-0.150301f,-0.217474f,-0.194141f,0.944682f)),
            new Pose(16, new Quaternion(0.203988f,-0.519307f,-0.142641f,0.817535f), new Quaternion(0.226119f,0.134337f,-0.058025f,0.963046f), new Quaternion(-0.150316f,-0.217399f,-0.194129f,0.944699f)),
            new Pose(17, new Quaternion(0.143838f,-0.4643f,-0.080726f,0.870183f), new Quaternion(0.224912f,0.115034f,-0.06254f,0.965542f), new Quaternion(-0.150357f,-0.217202f,-0.194098f,0.944745f)),
            new Pose(18, new Quaternion(0.10075f,-0.402505f,-0.028932f,0.909397f), new Quaternion(0.224094f,0.102674f,-0.065411f,0.966934f), new Quaternion(-0.152604f,-0.206198f,-0.192335f,0.947207f)),
            new Pose(21, new Quaternion(0.063445f,-0.321122f,0.024833f,0.944584f), new Quaternion(0.220261f,0.050645f,-0.077341f,0.97105f), new Quaternion(-0.166098f,-0.167305f,-0.155285f,0.959326f)),
            new Pose(24, new Quaternion(-0.083206f,-0.332077f,0.0359f,0.938889f), new Quaternion(0.318522f,-0.031989f,-0.143751f,0.936406f), new Quaternion(-0.178837f,-0.089492f,-0.133806f,0.970621f)),
            new Pose(27, new Quaternion(-0.399002f,0.2815f,0.093625f,0.867635f), new Quaternion(0.573337f,-0.119339f,-0.353023f,0.72967f), new Quaternion(0.050172f,0.07866f,-0.160847f,0.98256f)),
            new Pose(30, new Quaternion(-0.416828f,0.861799f,0.142152f,-0.251695f), new Quaternion(0.713456f,0.179791f,-0.091818f,0.670988f), new Quaternion(0.034598f,0.529758f,0.163334f,0.831554f)),
            new Pose(33, new Quaternion(-0.346822f,0.918583f,0.062838f,-0.178803f), new Quaternion(0.363815f,0.240778f,-0.046821f,0.898595f), new Quaternion(-0.091788f,0.522991f,0.210061f,0.820932f)),
            new Pose(36, new Quaternion(-0.430309f,0.888664f,0.15631f,-0.026031f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.098104f,0.523763f,0.200319f,0.822144f)),
            new Pose(38, new Quaternion(-0.423945f,0.869538f,0.244608f,0.065885f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.100279f,0.524012f,0.196961f,0.822534f)),
        };
        static readonly Pose[] back =
        {
            new Pose(0, new Quaternion(-0.192883f,0.831352f,0.247173f,-0.458863f), new Quaternion(0.231192f,0.057108f,-0.079412f,0.967979f), new Quaternion(-0.16726f,0.242345f,0.115518f,0.948656f)),
            new Pose(3, new Quaternion(-0.206215f,0.927986f,0.184631f,-0.249456f), new Quaternion(0.231102f,0.231132f,-0.034875f,0.944433f), new Quaternion(-0.142687f,0.492986f,0.134071f,0.84772f)),
            new Pose(6, new Quaternion(-0.202255f,0.893817f,0.20537f,-0.343523f), new Quaternion(0.236527f,0.251352f,-0.03044f,0.938057f), new Quaternion(-0.105495f,0.524573f,0.188897f,0.823415f)),
            new Pose(9, new Quaternion(-0.194149f,0.887452f,0.174691f,-0.37976f), new Quaternion(0.31404f,0.245503f,-0.040415f,0.916228f), new Quaternion(-0.098642f,0.523826f,0.199488f,0.822242f)),
            new Pose(12, new Quaternion(-0.169196f,0.917871f,0.184107f,-0.308206f), new Quaternion(0.435148f,0.232579f,-0.056001f,0.867996f), new Quaternion(-0.093306f,0.523184f,0.207721f,0.821234f)),
            new Pose(13, new Quaternion(-0.171434f,0.933856f,0.205443f,-0.237311f), new Quaternion(0.468219f,0.228163f,-0.060258f,0.851517f), new Quaternion(-0.089941f,0.522752f,0.212908f,0.820556f)),
            new Pose(14, new Quaternion(-0.181528f,0.94423f,0.230893f,-0.148882f), new Quaternion(0.494211f,0.224399f,-0.063603f,0.83747f), new Quaternion(-0.085871f,0.522201f,0.219174f,0.819692f)),
            new Pose(15, new Quaternion(-0.19961f,0.942326f,0.26213f,-0.05887f), new Quaternion(0.511999f,0.221667f,-0.065892f,0.827272f), new Quaternion(-0.081177f,0.521529f,0.226392f,0.818636f)),
            new Pose(16, new Quaternion(-0.222059f,0.926676f,0.302195f,0.025288f), new Quaternion(0.524158f,0.219723f,-0.067457f,0.820018f), new Quaternion(-0.077163f,0.520921f,0.232557f,0.817682f)),
            new Pose(17, new Quaternion(-0.237951f,0.898539f,0.353562f,0.104885f), new Quaternion(0.546678f,0.215954f,-0.070355f,0.805951f), new Quaternion(-0.076728f,0.520853f,0.233225f,0.817576f)),
            new Pose(18, new Quaternion(-0.256608f,0.856901f,0.409097f,0.180311f), new Quaternion(0.571037f,0.211618f,-0.07349f,0.789768f), new Quaternion(-0.076728f,0.520853f,0.233225f,0.817576f)),
            new Pose(19, new Quaternion(-0.274022f,0.809134f,0.45976f,0.242559f), new Quaternion(0.592503f,0.20756f,-0.076252f,0.774626f), new Quaternion(-0.074693f,0.521102f,0.231957f,0.817967f)),
            new Pose(21, new Quaternion(-0.28622f,0.758037f,0.516806f,0.27635f), new Quaternion(0.593299f,0.197148f,-0.084196f,0.775912f), new Quaternion(-0.08172f,0.508587f,0.229722f,0.825765f)),
            new Pose(24, new Quaternion(-0.236582f,0.829805f,0.461939f,0.205099f), new Quaternion(0.420962f,0.184427f,-0.078458f,0.884659f), new Quaternion(-0.122399f,0.401798f,0.191045f,0.887175f)),
            new Pose(27, new Quaternion(-0.292952f,0.899913f,0.32273f,-0.013458f), new Quaternion(0.243347f,0.155892f,-0.056488f,0.955662f), new Quaternion(-0.168974f,0.191938f,0.126587f,0.958428f)),
            new Pose(30, new Quaternion(-0.322902f,0.883744f,0.211792f,-0.264337f), new Quaternion(0.225757f,0.128397f,-0.059418f,0.963856f), new Quaternion(-0.192204f,-0.039619f,0.031917f,0.980035f)),
            new Pose(33, new Quaternion(-0.326586f,0.825689f,0.109095f,-0.446853f), new Quaternion(0.225099f,0.117937f,-0.061863f,0.965191f), new Quaternion(-0.186668f,-0.227277f,-0.03979f,0.954943f)),
            new Pose(36, new Quaternion(-0.321136f,0.742036f,0.006713f,-0.588396f), new Quaternion(0.224191f,0.104115f,-0.065077f,0.96678f), new Quaternion(-0.171473f,-0.373973f,-0.084682f,0.907508f)),
            new Pose(39, new Quaternion(0.307881f,-0.658763f,0.065595f,0.683328f), new Quaternion(0.223538f,0.094575f,-0.067285f,0.96776f), new Quaternion(-0.160064f,-0.465636f,-0.105173f,0.864003f)),
            new Pose(42, new Quaternion(0.294262f,-0.606643f,0.087442f,0.733313f), new Quaternion(0.223923f,0.100159f,-0.065994f,0.967198f), new Quaternion(-0.16384f,-0.49676f,-0.097809f,0.846652f)),
            new Pose(45, new Quaternion(0.285471f,-0.559142f,0.097327f,0.772266f), new Quaternion(0.224191f,0.104113f,-0.065078f,0.96678f), new Quaternion(-0.185087f,-0.500585f,-0.061894f,0.843402f)),
            new Pose(48, new Quaternion(0.287115f,-0.527713f,0.139871f,0.787096f), new Quaternion(0.224373f,0.106827f,-0.064448f,0.966484f), new Quaternion(-0.214195f,-0.490269f,-0.010436f,0.844777f)),
            new Pose(50, new Quaternion(0.28114f,-0.525611f,0.165649f,0.785655f), new Quaternion(0.225088f,0.11776f,-0.061904f,0.965213f), new Quaternion(-0.222593f,-0.472822f,0.008834f,0.852534f)),
        };
        internal static Pose Sample(MoveId move, int age, bool defending)
        {
            if (defending) return guard[0];
            Pose[] arc = move switch
            {
                MoveId.Jab => jab,
                MoveId.Heavy => heavy,
                MoveId.WeaponUp => up,
                MoveId.WeaponDown => down,
                MoveId.WeaponForward => forward,
                MoveId.WeaponBack => back,
                MoveId.Cross => forward,
                MoveId.Finisher => back,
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
