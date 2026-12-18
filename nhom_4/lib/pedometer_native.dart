import 'package:pedometer/pedometer.dart';

Stream<int> cumulativeSteps() =>
    Pedometer.stepCountStream.map((sample) => sample.steps);
